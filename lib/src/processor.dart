import 'dart:async';
import 'package:drift/drift.dart';
import 'package:clock/clock.dart';
import 'config.dart';
import 'database.dart';
import 'events.dart';
import 'job.dart';
import 'monitor.dart';
import 'registry.dart';

class JobProcessor {
  final RelayConfig config;
  final RelayDatabase database;
  final HandlerRegistry registry;
  final ConnectivityMonitor monitor;
  final StreamController<RelayEvent> eventController;

  final Set<String> _runningJobIds = {};
  Timer? _pollingTimer;
  StreamSubscription<bool>? _connectivitySubscription;
  bool _isProcessing = false;
  final List<Timer> _retryTimers = [];

  JobProcessor({
    required this.config,
    required this.database,
    required this.registry,
    required this.monitor,
    required this.eventController,
  });

  void start() {
    _log(RelayLogLevel.info, 'Starting JobProcessor...');
    
    // Reset any jobs that were left in the 'running' state (e.g., due to crash/termination)
    _resetInterruptedJobs();

    // Listen to connectivity changes
    _connectivitySubscription = monitor.onConnectivityChanged.listen((connected) {
      _log(RelayLogLevel.debug, 'Connectivity changed: connected=$connected');
      if (connected) {
        processQueue();
      }
    });

    // Start periodic polling timer if interval is configured
    if (config.connectivityCheckInterval > Duration.zero) {
      _pollingTimer = Timer.periodic(config.connectivityCheckInterval, (_) async {
        final connected = await monitor.isConnected;
        if (connected) {
          processQueue();
        }
      });
    }

    // Trigger initial run
    processQueue();
  }

  void stop() {
    _log(RelayLogLevel.info, 'Stopping JobProcessor...');
    _connectivitySubscription?.cancel();
    _pollingTimer?.cancel();
    for (final timer in _retryTimers) {
      timer.cancel();
    }
    _retryTimers.clear();
  }

  Future<void> _resetInterruptedJobs() async {
    try {
      final runningJobs = await (database.select(database.relayJobTable)
            ..where((t) => t.status.equals(JobStatus.running.index)))
          .get();
      
      if (runningJobs.isNotEmpty) {
        _log(RelayLogLevel.info, 'Resetting ${runningJobs.length} interrupted running jobs to pending');
        for (final job in runningJobs) {
          await database.updateJob(RelayJobTableCompanion(
            id: Value(job.id),
            status: Value(JobStatus.pending),
            updatedAt: Value(clock.now()),
          ));
        }
        processQueue();
      }
    } catch (e) {
      _log(RelayLogLevel.error, 'Error resetting interrupted jobs: $e');
    }
  }

  Future<void> processQueue() async {
    if (_isProcessing) return;
    _isProcessing = true;

    try {
      final connected = await monitor.isConnected;
      if (!connected) {
        _log(RelayLogLevel.debug, 'Processor skipped: offline');
        _isProcessing = false;
        return;
      }

      final jobs = await database.getJobsToProcess();
      if (jobs.isEmpty) {
        _log(RelayLogLevel.debug, 'Processor: no jobs to process');
        _isProcessing = false;
        return;
      }

      _log(RelayLogLevel.debug, 'Processor found ${jobs.length} candidate jobs to process');

      for (final jobData in jobs) {
        if (_runningJobIds.length >= config.maxConcurrentJobs) {
          _log(RelayLogLevel.debug, 'Processor reached maxConcurrentJobs limit (${config.maxConcurrentJobs})');
          break;
        }

        if (_runningJobIds.contains(jobData.id)) {
          continue;
        }

        final job = relayJobFromData(jobData);
        _runningJobIds.add(job.id);
        
        // Execute asynchronously
        _executeJob(job);
      }
    } catch (e) {
      _log(RelayLogLevel.error, 'Error in processQueue: $e');
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _executeJob(RelayJob job) async {
    _log(RelayLogLevel.info, 'Processing job: ${job.jobType} (${job.id}), priority=${job.priority}');

    try {
      // 1. Mark status as running
      await database.updateJob(RelayJobTableCompanion(
        id: Value(job.id),
        status: Value(JobStatus.running),
        updatedAt: Value(clock.now()),
      ));

      // Check handler availability
      if (!registry.hasHandler(job.jobType)) {
        throw Exception('No handler registered for job type: ${job.jobType}');
      }

      // 2. Execute handler
      await registry.execute(job.jobType, job.payload);

      // 3. Handle success: Delete from database
      await database.deleteJob(job.id);
      _log(RelayLogLevel.info, 'Job succeeded: ${job.jobType} (${job.id})');
      eventController.add(JobSucceeded(jobId: job.id, jobType: job.jobType));

      // 4. Check for QueueDrained
      await _checkQueueDrained();

    } catch (error) {
      _log(RelayLogLevel.warning, 'Job failed: ${job.jobType} (${job.id}), error: $error');
      
      final isFatal = error is RelayFatalException;
      final attempt = job.retries + 1;
      final exhausted = attempt >= config.maxRetries;
      final errorStr = error.toString();

      // Emit failure event
      eventController.add(JobFailed(
        jobId: job.id,
        jobType: job.jobType,
        error: errorStr,
        attempt: attempt,
      ));

      if (isFatal || exhausted) {
        // Mark as dead
        _log(RelayLogLevel.error, 'Job dead: ${job.jobType} (${job.id}) - fatal=$isFatal, exhausted=$exhausted');
        await database.updateJob(RelayJobTableCompanion(
          id: Value(job.id),
          status: Value(JobStatus.dead),
          retries: Value(attempt),
          lastError: Value(errorStr),
          nextRetryAt: Value(null),
          updatedAt: Value(clock.now()),
        ));
        eventController.add(JobDead(jobId: job.id, jobType: job.jobType));
      } else {
        // Calculate backoff
        final backoffDelay = config.retryBackoff.getDelayForAttempt(attempt);
        _log(RelayLogLevel.info, 'Scheduling retry for job ${job.id} in ${backoffDelay.inSeconds}s (attempt $attempt)');

        await database.updateJob(RelayJobTableCompanion(
          id: Value(job.id),
          status: Value(JobStatus.failed),
          retries: Value(attempt),
          lastError: Value(errorStr),
          nextRetryAt: Value(clock.now().add(backoffDelay)),
          updatedAt: Value(clock.now()),
        ));

        // Schedule timer to trigger queue processing when delay is completed
        final timer = Timer(backoffDelay, () {
          processQueue();
        });
        _retryTimers.add(timer);
      }
    } finally {
      _runningJobIds.remove(job.id);
      // Trigger processor again in case there are slots or new jobs
      processQueue();
    }
  }

  Future<void> _checkQueueDrained() async {
    try {
      final count = await (database.select(database.relayJobTable)
            ..where((t) => t.status.isIn([
                  JobStatus.pending.index,
                  JobStatus.failed.index,
                  JobStatus.running.index
                ])))
          .get();
      if (count.isEmpty) {
        _log(RelayLogLevel.debug, 'Queue completely drained, emitting QueueDrained event');
        eventController.add(QueueDrained());
      }
    } catch (e) {
      _log(RelayLogLevel.error, 'Error checking queue drained: $e');
    }
  }

  void _log(RelayLogLevel level, String message) {
    if (config.logLevel.index >= level.index && config.logLevel != RelayLogLevel.none) {
      // ignore: avoid_print
      print('[Relay] [${level.name.toUpperCase()}] $message');
    }
  }
}

class RelayFatalException implements Exception {
  final String message;
  RelayFatalException(this.message);

  @override
  String toString() => 'RelayFatalException: $message';
}
