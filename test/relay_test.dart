import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:relay_job_queue/relay_job_queue.dart';
import 'package:relay_job_queue/src/monitor.dart';

class TestPayload {
  final String message;
  TestPayload(this.message);

  Map<String, dynamic> toJson() => {'message': message};

  factory TestPayload.fromJson(Map<String, dynamic> json) {
    return TestPayload(json['message'] as String);
  }
}

void main() {
  late MockConnectivityMonitor monitor;

  setUp(() {
    monitor = MockConnectivityMonitor(initialConnection: false);
  });

  tearDown(() async {
    await Relay.dispose();
  });

  group('Relay Job Queue Tests', () {
    test('Initialization and registering handlers works', () async {
      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          connectivityCheckInterval: Duration.zero, // Disable automatic polling
        ),
        mockMonitor: monitor,
      );

      var handlerCalled = false;
      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {
          expect(payload.message, 'hello');
          handlerCalled = true;
        },
        fromJson: TestPayload.fromJson,
      );

      final jobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('hello'),
      );

      expect(jobId, isNotEmpty);

      final job = await Relay.find(jobId);
      expect(job, isNotNull);
      expect(job!.jobType, 'test_job');
      expect(job.status, JobStatus.pending);
      expect(handlerCalled, isFalse);
    });

    test('Processing occurs when connectivity is restored', () async {
      final completer = Completer<void>();

      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          connectivityCheckInterval: Duration.zero,
        ),
        mockMonitor: monitor,
      );

      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {
          expect(payload.message, 'restore_test');
        },
        fromJson: TestPayload.fromJson,
      );

      Relay.events.listen((event) {
        if (event is JobSucceeded) {
          completer.complete();
        }
      });

      final jobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('restore_test'),
      );

      final initialSnapshot = await Relay.snapshot();
      expect(initialSnapshot.pending, 1);

      // Now toggle connection to online
      monitor.setConnected(true);

      await completer.future;
      await Future.delayed(const Duration(milliseconds: 5));

      // Job should be deleted upon success
      final finalSnapshot = await Relay.snapshot();
      expect(finalSnapshot.pending, 0);
      final job = await Relay.find(jobId);
      expect(job, isNull);
    });

    test('High priority jobs are processed first', () async {
      final processedTypes = <String>[];
      final completer = Completer<void>();

      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          connectivityCheckInterval: Duration.zero,
          maxConcurrentJobs: 1, // Sequential execution
        ),
        mockMonitor: monitor,
      );

      // Register generic handler that records what message it processed
      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {
          processedTypes.add(payload.message);
        },
        fromJson: TestPayload.fromJson,
      );

      var successCount = 0;
      Relay.events.listen((event) {
        if (event is JobSucceeded) {
          successCount++;
          if (successCount == 3) {
            completer.complete();
          }
        }
      });

      // Enqueue in this order:
      // 1. Normal priority
      // 2. Low priority
      // 3. High priority
      await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('normal'),
        priority: JobPriority.normal,
      );

      await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('low'),
        priority: JobPriority.low,
      );

      await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('high'),
        priority: JobPriority.high,
      );

      // Connect online to trigger execution
      monitor.setConnected(true);

      await completer.future;
      await Future.delayed(const Duration(milliseconds: 5));

      // Order should be: high, normal, low
      expect(processedTypes, ['high', 'normal', 'low']);
    });

    test('Idempotency key prevents duplicate jobs', () async {
      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          connectivityCheckInterval: Duration.zero,
        ),
        mockMonitor: monitor,
      );

      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {},
        fromJson: TestPayload.fromJson,
      );

      final id1 = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('test'),
        idempotencyKey: 'same-key',
      );

      final id2 = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('another'),
        idempotencyKey: 'same-key',
      );

      expect(id1, id2); // Must be the same ID, didn't create duplicate

      final snapshot = await Relay.snapshot();
      expect(snapshot.jobs.length, 1);
    });

    test('Job retries with backoff and then dies', () async {
      final failures = <int>[];
      final eventCompleter = Completer<void>();

      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          maxRetries: 3,
          retryBackoff: BackoffStrategy.fixed(const Duration(milliseconds: 10)),
          connectivityCheckInterval: Duration.zero,
        ),
        mockMonitor: monitor,
      );

      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {
          throw Exception('network failure');
        },
        fromJson: TestPayload.fromJson,
      );

      final jobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('retry_test'),
      );

      // Listen to events to track progress
      Relay.events.listen((event) {
        if (event is JobFailed) {
          failures.add(event.attempt);
        } else if (event is JobDead) {
          if (event.jobId == jobId) {
            eventCompleter.complete();
          }
        }
      });

      monitor.setConnected(true);

      await eventCompleter.future;
      await Future.delayed(const Duration(milliseconds: 5));

      expect(failures, [1, 2, 3]);

      final job = await Relay.find(jobId);
      expect(job, isNotNull);
      expect(job!.status, JobStatus.dead);
      expect(job.retries, 3);
      expect(job.lastError, contains('network failure'));
    });

    test('RelayFatalException jumps straight to dead status', () async {
      final completer = Completer<void>();
      var failuresCount = 0;

      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          maxRetries: 5,
          connectivityCheckInterval: Duration.zero,
        ),
        mockMonitor: monitor,
      );

      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {
          throw RelayFatalException('invalid inputs');
        },
        fromJson: TestPayload.fromJson,
      );

      final jobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('fatal_test'),
      );

      Relay.events.listen((event) {
        if (event is JobFailed) {
          failuresCount++;
        } else if (event is JobDead) {
          completer.complete();
        }
      });

      monitor.setConnected(true);

      await completer.future;
      await Future.delayed(const Duration(milliseconds: 5));

      expect(failuresCount, 1); // Only 1 attempt instead of maxRetries 5
      final job = await Relay.find(jobId);
      expect(job, isNotNull);
      expect(job!.status, JobStatus.dead);
      expect(job.retries, 1);
    });

    test('Cancel, clear and manual retry operations', () async {
      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          maxRetries: 1,
          connectivityCheckInterval: Duration.zero,
        ),
        mockMonitor: monitor,
      );

      var shouldFail = true;
      Relay.register<TestPayload>(
        jobType: 'test_job',
        handler: (payload) async {
          if (shouldFail) {
            throw Exception('fail');
          }
        },
        fromJson: TestPayload.fromJson,
      );

      final jobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('cancel_test'),
      );

      // Cancel it
      await Relay.cancel(jobId);
      expect(await Relay.find(jobId), isNull);

      // Add a job that will fail to dead
      final deadJobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_job',
        payload: TestPayload('fail'),
      );

      final deadCompleter = Completer<void>();
      Relay.events.listen((event) {
        if (event is JobDead && event.jobId == deadJobId) {
          deadCompleter.complete();
        }
      });

      monitor.setConnected(true);
      await deadCompleter.future;

      var job = await Relay.find(deadJobId);
      expect(job!.status, JobStatus.dead);

      // Set handler to succeed now
      shouldFail = false;

      final successCompleter = Completer<void>();
      Relay.events.listen((event) {
        if (event is JobSucceeded && event.jobId == deadJobId) {
          successCompleter.complete();
        }
      });

      // Bypasses backoff/dead status
      await Relay.retry(deadJobId);

      await successCompleter.future;
      await Future.delayed(const Duration(milliseconds: 5));

      expect(await Relay.find(deadJobId), isNull); // Removed on success
    });
  });
}
