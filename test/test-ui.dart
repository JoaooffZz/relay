// ignore_for_file: avoid_print, file_names
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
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

  group('Relay UI Widgets Tests', () {
    testWidgets('RelayJobBuilder displays pending, running, failed, and dead states', (WidgetTester tester) async {
      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          connectivityCheckInterval: Duration.zero,
          maxRetries: 2,
          retryBackoff: BackoffStrategy.fixed(const Duration(seconds: 5)),
        ),
        mockMonitor: monitor,
      );

      Relay.register<TestPayload>(
        jobType: 'test_ui_job',
        handler: (payload) async {
          if (payload.message == 'fail') {
            throw Exception('failure');
          }
        },
        fromJson: TestPayload.fromJson,
      );

      // Enqueue job
      final jobId = await Relay.enqueue<TestPayload>(
        jobType: 'test_ui_job',
        payload: TestPayload('fail'),
      );

      // Build RelayJobBuilder
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RelayJobBuilder(
            jobId: jobId,
            builder: (context, job) {
              print('UI Job status: ${job?.status}, retries: ${job?.retries}');
              if (job == null) {
                return const Text('Completed');
              }
              switch (job.status) {
                case JobStatus.pending:
                  return const Text('Job is pending');
                case JobStatus.running:
                  return const Text('Job is running');
                case JobStatus.failed:
                  return Text('Job failed: ${job.retries}');
                case JobStatus.dead:
                  return const Text('Job is dead');
                default:
                  return const Text('Unknown state');
              }
            },
          ),
        ),
      ));

      // 1. Initial State should be pending (since monitor is offline)
      await tester.pump();
      expect(find.text('Job is pending'), findsOneWidget);

      // 2. Connect online. The job will start running, then fail, and go to failed status
      monitor.setConnected(true);

      // Let the first run execute (which happens immediately when connected)
      await tester.pump(const Duration(milliseconds: 50));

      // Check if it failed
      expect(find.text('Job failed: 1'), findsOneWidget);

      // 3. Now pump 5 seconds to fire the retry timer
      print('Before pumping 5 seconds. Current time: ${tester.binding.clock.now()}');
      await tester.pump(const Duration(seconds: 5));
      print('After pumping 5 seconds. Current time: ${tester.binding.clock.now()}');
      await tester.pumpAndSettle();

      final currentJob = await Relay.find(jobId);
      print('Final database job status: ${currentJob?.status}, retries: ${currentJob?.retries}');

      // Should be dead now
      expect(find.text('Job is dead'), findsOneWidget);
    });

    testWidgets('Relay snapshotStream pending indicator banner test', (WidgetTester tester) async {
      await Relay.init(
        config: RelayConfig(
          databaseConnection: NativeDatabase.memory(),
          connectivityCheckInterval: Duration.zero,
        ),
        mockMonitor: monitor,
      );

      Relay.register<TestPayload>(
        jobType: 'test_ui_job',
        handler: (payload) async {},
        fromJson: TestPayload.fromJson,
      );

      // Build StatusBanner
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StreamBuilder<RelaySnapshot>(
            stream: Relay.snapshotStream,
            builder: (context, snapshot) {
              final count = snapshot.data?.pending ?? 0;
              if (count == 0) {
                return const Text('No pending jobs');
              }
              return Text('$count action(s) pending — waiting for connection');
            },
          ),
        ),
      ));

      // Initial state: no jobs enqueued yet
      await tester.pump();
      expect(find.text('No pending jobs'), findsOneWidget);

      // Enqueue job 1
      await Relay.enqueue<TestPayload>(
        jobType: 'test_ui_job',
        payload: TestPayload('job1'),
      );

      await tester.pump(Duration.zero);
      expect(find.text('1 action(s) pending — waiting for connection'), findsOneWidget);

      // Enqueue job 2
      await Relay.enqueue<TestPayload>(
        jobType: 'test_ui_job',
        payload: TestPayload('job2'),
      );

      await tester.pump(Duration.zero);
      expect(find.text('2 action(s) pending — waiting for connection'), findsOneWidget);
    });
  });
}
