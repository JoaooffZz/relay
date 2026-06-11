import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import 'package:clock/clock.dart';
import 'src/config.dart';
import 'src/database.dart';
import 'src/events.dart';
import 'src/job.dart';
import 'src/monitor.dart';
import 'src/processor.dart';
import 'src/registry.dart';

export 'src/config.dart';
export 'src/events.dart';
export 'src/job.dart';
export 'src/processor.dart' show RelayFatalException;
export 'src/widgets.dart';

class Relay {
  static RelayConfig? _config;
  static RelayDatabase? _database;
  static HandlerRegistry? _registry;
  static ConnectivityMonitor? _monitor;
  static JobProcessor? _processor;
  static StreamController<RelayEvent>? _eventController;
  static StreamController<RelaySnapshot>? _snapshotController;
  static const _uuid = Uuid();

  Relay._();

  static Future<void> init({
    required RelayConfig config,
    ConnectivityMonitor? mockMonitor,
  }) async {
    _config = config;
    _database = RelayDatabase(config.databaseConnection);
    _registry = HandlerRegistry();
    _monitor = mockMonitor ?? RealConnectivityMonitor();
    _eventController = StreamController<RelayEvent>.broadcast();
    _snapshotController = StreamController<RelaySnapshot>.broadcast();

    _processor = JobProcessor(
      config: _config!,
      database: _database!,
      registry: _registry!,
      monitor: _monitor!,
      eventController: _eventController!,
    );

    // Sync snapshot controller on every event
    _eventController!.stream.listen((_) async {
      if (_snapshotController != null && !_snapshotController!.isClosed) {
        final snap = await snapshot();
        _snapshotController!.add(snap);
      }
    });

    _processor!.start();
  }

  static void register<T>({
    required String jobType,
    required Future<void> Function(T payload) handler,
    required T Function(Map<String, dynamic> json) fromJson,
  }) {
    _ensureInitialized();
    _registry!.register<T>(
      jobType: jobType,
      handler: handler,
      fromJson: fromJson,
    );
  }

  static Future<String> enqueue<T>({
    required String jobType,
    required T payload,
    JobPriority priority = JobPriority.normal,
    Duration? delay,
    String? idempotencyKey,
  }) async {
    _ensureInitialized();

    // Call toJson dynamically on T
    final payloadJson = (payload as dynamic).toJson() as Map<String, dynamic>;

    if (idempotencyKey != null) {
      final existing = await _database!.getJobByIdempotencyKey(idempotencyKey);
      if (existing != null) {
        return existing.id;
      }
    }

    final jobId = _uuid.v4();
    final now = clock.now();
    final nextRetryAt = delay != null ? now.add(delay) : null;

    final companion = RelayJobTableCompanion(
      id: Value(jobId),
      jobType: Value(jobType),
      payload: Value(jsonEncode(payloadJson)),
      priority: Value(priority),
      status: Value(JobStatus.pending),
      retries: Value(0),
      lastError: Value(null),
      nextRetryAt: Value(nextRetryAt),
      idempotencyKey: Value(idempotencyKey),
      createdAt: Value(now),
      updatedAt: Value(now),
    );

    await _database!.insertJob(companion);

    // Trigger queue processing
    _processor!.processQueue();

    // Trigger snapshot update
    final snap = await snapshot();
    _snapshotController?.add(snap);

    return jobId;
  }

  static Future<void> cancel(String jobId) async {
    _ensureInitialized();
    final job = await _database!.getJob(jobId);
    if (job != null) {
      if (job.status == JobStatus.pending ||
          job.status == JobStatus.failed ||
          job.status == JobStatus.dead) {
        await _database!.deleteJob(jobId);
        final snap = await snapshot();
        _snapshotController?.add(snap);
      }
    }
  }

  static Future<void> retry(String jobId) async {
    _ensureInitialized();
    final jobData = await _database!.getJob(jobId);
    if (jobData != null) {
      final updatedCompanion = RelayJobTableCompanion(
        id: Value(jobId),
        status: Value(JobStatus.pending),
        nextRetryAt: Value(clock.now()),
        updatedAt: Value(clock.now()),
      );
      await _database!.updateJob(updatedCompanion);

      _processor!.processQueue();

      final snap = await snapshot();
      _snapshotController?.add(snap);
    }
  }

  static Future<void> clear({JobStatus? status}) async {
    _ensureInitialized();
    await _database!.clearJobs(status: status);
    final snap = await snapshot();
    _snapshotController?.add(snap);
  }

  static Future<RelayJob?> find(String jobId) async {
    _ensureInitialized();
    final data = await _database!.getJob(jobId);
    if (data == null) return null;
    return relayJobFromData(data);
  }

  static Future<RelaySnapshot> snapshot() async {
    _ensureInitialized();
    final list = await _database!.getAllJobs();
    
    int pending = 0;
    int running = 0;
    int failed = 0;
    int dead = 0;

    final jobs = list.map((data) {
      final job = relayJobFromData(data);
      switch (job.status) {
        case JobStatus.pending:
          pending++;
          break;
        case JobStatus.running:
          running++;
          break;
        case JobStatus.failed:
          failed++;
          break;
        case JobStatus.dead:
          dead++;
          break;
        case JobStatus.success:
          break;
      }
      return job;
    }).toList();

    return RelaySnapshot(
      pending: pending,
      running: running,
      failed: failed,
      dead: dead,
      jobs: jobs,
    );
  }

  static Stream<RelaySnapshot> get snapshotStream {
    _ensureInitialized();
    final controller = StreamController<RelaySnapshot>.broadcast();
    
    snapshot().then((snap) {
      if (!controller.isClosed) {
        controller.add(snap);
      }
    });

    final subscription = _snapshotController!.stream.listen((snap) {
      if (!controller.isClosed) {
        controller.add(snap);
      }
    });

    controller.onCancel = () {
      subscription.cancel();
      controller.close();
    };

    return controller.stream;
  }

  static Stream<RelayEvent> get events {
    _ensureInitialized();
    return _eventController!.stream;
  }

  static void _ensureInitialized() {
    if (_config == null || _database == null || _registry == null || _monitor == null || _processor == null) {
      throw StateError('Relay is not initialized. Call Relay.init() first.');
    }
  }

  static Future<void> dispose() async {
    try {
      _processor?.stop();
    } catch (_) {}
    try {
      await _database?.close();
    } catch (_) {}
    try {
      await _eventController?.close();
    } catch (_) {}
    try {
      await _snapshotController?.close();
    } catch (_) {}
    _config = null;
    _database = null;
    _registry = null;
    _monitor = null;
    _processor = null;
    _eventController = null;
    _snapshotController = null;
  }
}
