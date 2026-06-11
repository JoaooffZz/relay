// ignore_for_file: avoid_print
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:drift/native.dart';
import 'package:clock/clock.dart';
import 'package:relay_job_queue/relay_job_queue.dart';
import 'package:relay_job_queue/src/monitor.dart';

class DemoPayload {
  final String message;
  DemoPayload(this.message);

  Map<String, dynamic> toJson() => {'message': message};
  factory DemoPayload.fromJson(Map<String, dynamic> json) =>
      DemoPayload(json['message'] as String);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final mockMonitor = MockConnectivityMonitor(initialConnection: true);

  await Relay.init(
    config: RelayConfig(
      databaseConnection: NativeDatabase.memory(),
      maxRetries: 3,
      retryBackoff: BackoffStrategy.fixed(const Duration(seconds: 4)),
      connectivityCheckInterval: const Duration(seconds: 1),
      logLevel: RelayLogLevel.debug,
    ),
    mockMonitor: mockMonitor,
  );

  // Register Handlers
  Relay.register<DemoPayload>(
    jobType: 'success_job',
    handler: (payload) async {
      await Future.delayed(const Duration(seconds: 1));
      print('✅ success_job executed: ${payload.message}');
    },
    fromJson: DemoPayload.fromJson,
  );

  Relay.register<DemoPayload>(
    jobType: 'retry_job',
    handler: (payload) async {
      await Future.delayed(const Duration(seconds: 1));
      print('❌ retry_job executing and failing: ${payload.message}');
      throw Exception('Simulation Network Connection Timeout');
    },
    fromJson: DemoPayload.fromJson,
  );

  Relay.register<DemoPayload>(
    jobType: 'fatal_job',
    handler: (payload) async {
      await Future.delayed(const Duration(seconds: 1));
      print('💀 fatal_job executing and failing fatally: ${payload.message}');
      throw RelayFatalException('Fatal 400 Bad Request');
    },
    fromJson: DemoPayload.fromJson,
  );

  runApp(RelayPlaygroundApp(mockMonitor: mockMonitor));
}

class RelayPlaygroundApp extends StatelessWidget {
  final MockConnectivityMonitor mockMonitor;

  const RelayPlaygroundApp({super.key, required this.mockMonitor});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Relay Neubrutalist Playground',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF121212),
        primaryColor: const Color(0xFF00FF66),
      ),
      home: PlaygroundHomeScreen(mockMonitor: mockMonitor),
    );
  }
}

class PlaygroundHomeScreen extends StatefulWidget {
  final MockConnectivityMonitor mockMonitor;

  const PlaygroundHomeScreen({super.key, required this.mockMonitor});

  @override
  State<PlaygroundHomeScreen> createState() => _PlaygroundHomeScreenState();
}

class _PlaygroundHomeScreenState extends State<PlaygroundHomeScreen> {
  bool _isConnected = true;
  String _selectedJobType = 'success_job';
  JobPriority _selectedPriority = JobPriority.normal;
  Duration? _selectedDelay;
  final TextEditingController _idempotencyController = TextEditingController();

  final List<String> _logs = [];
  late StreamSubscription _eventSubscription;

  @override
  void initState() {
    super.initState();
    _isConnected = true;
    _eventSubscription = Relay.events.listen((event) {
      if (mounted) {
        setState(() {
          final timeStr = clock.now().toLocal().toString().substring(11, 19);
          switch (event) {
            case JobSucceeded(:final jobId, :final jobType):
              _logs.add('[$timeStr] ✅ $jobType ($jobId) Succeeded');
            case JobFailed(
              :final jobId,
              :final jobType,
              :final error,
              :final attempt,
            ):
              _logs.add(
                '[$timeStr] ❌ $jobType ($jobId) Failed (Attempt $attempt): $error',
              );
            case JobDead(:final jobId, :final jobType):
              _logs.add(
                '[$timeStr] 💀 $jobType ($jobId) is Dead (Exhausted retries)',
              );
            case QueueDrained():
              _logs.add('[$timeStr] 🔋 Queue completely drained');
          }
          if (_logs.length > 50) _logs.removeAt(0);
        });
      }
    });
  }

  @override
  void dispose() {
    _eventSubscription.cancel();
    _idempotencyController.dispose();
    super.dispose();
  }

  void _enqueueJob() async {
    final payloadMessage =
        'Message enqueued at ${clock.now().toLocal().toString().substring(11, 19)}';

    await Relay.enqueue<DemoPayload>(
      jobType: _selectedJobType,
      payload: DemoPayload(payloadMessage),
      priority: _selectedPriority,
      delay: _selectedDelay,
      idempotencyKey: _idempotencyController.text.isNotEmpty
          ? _idempotencyController.text
          : null,
    );

    _idempotencyController.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;
    final isTablet = screenWidth >= 600 && screenWidth < 900;
    final isCompact = screenWidth < 900;
    final bodyPadding = isMobile ? 12.0 : 20.0;

    return Scaffold(
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(isMobile ? 60.0 : 80.0),
        child: Container(
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Colors.black, width: 3.0),
            ),
          ),
          child: AppBar(
            backgroundColor: const Color(0xFF1E1E1E),
            elevation: 0.0,
            toolbarHeight: isMobile ? 60.0 : 80.0,
            title: Text(
              '⚡ RELAY PLAYGROUND',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: isMobile ? 16.0 : (isTablet ? 20.0 : 24.0),
                letterSpacing: 1.2,
                color: const Color(0xFF00FF66),
              ),
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(bodyPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Connectivity Switch Neubrutalist Style
            GestureDetector(
              onTap: () {
                setState(() {
                  _isConnected = !_isConnected;
                  widget.mockMonitor.setConnected(_isConnected);
                });
              },
              child: NeubrutalistCard(
                backgroundColor: _isConnected ? const Color(0xFF00FF66) : const Color(0xFFFE5F55),
                shadowColor: Colors.black,
                child: isMobile
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _isConnected ? 'NETWORK: ONLINE' : 'NETWORK: OFFLINE',
                            style: const TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.w900,
                              fontSize: 14.0,
                            ),
                          ),
                          const SizedBox(height: 10.0),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                            decoration: BoxDecoration(
                              color: Colors.black,
                              borderRadius: BorderRadius.circular(4.0),
                            ),
                            child: Text(
                              _isConnected ? 'TAP TO GO OFFLINE' : 'TAP TO GO ONLINE',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12.0,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _isConnected ? 'NETWORK STATUS: ONLINE' : 'NETWORK STATUS: OFFLINE',
                            style: const TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.w900,
                              fontSize: 16.0,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                            decoration: BoxDecoration(
                              color: Colors.black,
                              borderRadius: BorderRadius.circular(4.0),
                            ),
                            child: Text(
                              _isConnected ? 'GO OFFLINE' : 'GO ONLINE',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12.0,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 24.0),

            // Metrics Board — 2x2 grid on mobile, single row on wider screens
            StreamBuilder<RelaySnapshot>(
              stream: Relay.snapshotStream,
              builder: (context, snapshot) {
                final pending = snapshot.data?.pending ?? 0;
                final running = snapshot.data?.running ?? 0;
                final failed = snapshot.data?.failed ?? 0;
                final dead = snapshot.data?.dead ?? 0;

                if (isMobile) {
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _buildMetricCard('PENDING', '$pending', const Color(0xFFFFDE43)),
                          ),
                          const SizedBox(width: 12.0),
                          Expanded(
                            child: _buildMetricCard('RUNNING', '$running', const Color(0xFFB87DFF)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12.0),
                      Row(
                        children: [
                          Expanded(
                            child: _buildMetricCard('FAILED', '$failed', const Color(0xFFFFB347)),
                          ),
                          const SizedBox(width: 12.0),
                          Expanded(
                            child: _buildMetricCard('DEAD', '$dead', const Color(0xFFFE5F55)),
                          ),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(
                      child: _buildMetricCard('PENDING', '$pending', const Color(0xFFFFDE43)),
                    ),
                    const SizedBox(width: 12.0),
                    Expanded(
                      child: _buildMetricCard('RUNNING', '$running', const Color(0xFFB87DFF)),
                    ),
                    const SizedBox(width: 12.0),
                    Expanded(
                      child: _buildMetricCard('FAILED', '$failed', const Color(0xFFFFB347)),
                    ),
                    const SizedBox(width: 12.0),
                    Expanded(
                      child: _buildMetricCard('DEAD', '$dead', const Color(0xFFFE5F55)),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24.0),

            // Enqueue Controls + Event Logger — stacked on compact, side-by-side on desktop
            if (isCompact) ...[
              // Enqueue Controls (full width)
              _buildEnqueueCard(),
              const SizedBox(height: 20.0),
              // Real-time Event Logs (full width)
              _buildEventLoggerCard(isMobile: isMobile),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 5,
                    child: _buildEnqueueCard(),
                  ),
                  const SizedBox(width: 20.0),
                  Expanded(
                    flex: 6,
                    child: _buildEventLoggerCard(isMobile: isMobile),
                  ),
                ],
              ),
            const SizedBox(height: 24.0),

            // Live Queue List View
            NeubrutalistCard(
              backgroundColor: const Color(0xFF1E1E1E),
              shadowColor: const Color(0xFFFFDE43),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  isMobile
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'LIVE JOB QUEUE',
                              style: TextStyle(
                                fontSize: 16.0,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFFFFDE43),
                              ),
                            ),
                            const SizedBox(height: 10.0),
                            Align(
                              alignment: Alignment.centerRight,
                              child: NeubrutalistButton(
                                padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                                backgroundColor: const Color(0xFFFFDE43),
                                onPressed: () async {
                                  await Relay.clear();
                                  setState(() {});
                                },
                                child: const Text(
                                  'CLEAR QUEUE',
                                  style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 11.0),
                                ),
                              ),
                            ),
                          ],
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'LIVE JOB QUEUE',
                              style: TextStyle(
                                fontSize: 18.0,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFFFFDE43),
                              ),
                            ),
                            NeubrutalistButton(
                              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                              backgroundColor: const Color(0xFFFFDE43),
                              onPressed: () async {
                                await Relay.clear();
                                setState(() {});
                              },
                              child: const Text(
                                'CLEAR QUEUE',
                                style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 11.0),
                              ),
                            ),
                          ],
                        ),
                  const SizedBox(height: 16.0),
                  StreamBuilder<RelaySnapshot>(
                    stream: Relay.snapshotStream,
                    builder: (context, snapshot) {
                      final jobs = snapshot.data?.jobs ?? [];
                      if (jobs.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32.0),
                          child: Center(
                            child: Text(
                              'Queue is empty. Enqueue a job above to test!',
                              style: TextStyle(color: Colors.grey),
                            ),
                          ),
                        );
                      }

                      return ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: jobs.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 12.0),
                        itemBuilder: (context, index) {
                          final job = jobs[index];
                          return _buildJobRow(job);
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricCard(String title, String count, Color color) {
    return NeubrutalistCard(
      backgroundColor: color,
      shadowColor: Colors.black,
      padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 8.0),
      child: Column(
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 10.0,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4.0),
          Text(
            count,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 24.0,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12.0),
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        border: Border.all(color: Colors.black, width: 2.0),
        borderRadius: BorderRadius.circular(4.0),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          items: items,
          onChanged: onChanged,
          isExpanded: true,
          dropdownColor: const Color(0xFF1E1E1E),
        ),
      ),
    );
  }

  Widget _buildEnqueueCard() {
    return NeubrutalistCard(
      backgroundColor: const Color(0xFF1E1E1E),
      shadowColor: const Color(0xFF00FF66),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'ENQUEUE NEW JOB',
            style: TextStyle(
              fontSize: 18.0,
              fontWeight: FontWeight.w900,
              color: Color(0xFF00FF66),
            ),
          ),
          const SizedBox(height: 16.0),

          // Job Type
          const Text('JOB TYPE', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.0)),
          const SizedBox(height: 6.0),
          _buildDropdown<String>(
            value: _selectedJobType,
            items: const [
              DropdownMenuItem(value: 'success_job', child: Text('Success Task (1s)')),
              DropdownMenuItem(value: 'retry_job', child: Text('Failing Task (will retry)')),
              DropdownMenuItem(value: 'fatal_job', child: Text('Fatal Task (direct dead)')),
            ],
            onChanged: (val) {
              if (val != null) setState(() => _selectedJobType = val);
            },
          ),
          const SizedBox(height: 16.0),

          // Priority
          const Text('PRIORITY', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.0)),
          const SizedBox(height: 6.0),
          _buildDropdown<JobPriority>(
            value: _selectedPriority,
            items: const [
              DropdownMenuItem(value: JobPriority.low, child: Text('Low Priority')),
              DropdownMenuItem(value: JobPriority.normal, child: Text('Normal Priority')),
              DropdownMenuItem(value: JobPriority.high, child: Text('High Priority')),
            ],
            onChanged: (val) {
              if (val != null) setState(() => _selectedPriority = val);
            },
          ),
          const SizedBox(height: 16.0),

          // Delay
          const Text('DELAY', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.0)),
          const SizedBox(height: 6.0),
          _buildDropdown<Duration?>(
            value: _selectedDelay,
            items: const [
              DropdownMenuItem(value: null, child: Text('No Delay')),
              DropdownMenuItem(value: Duration(seconds: 5), child: Text('5 Seconds Delay')),
              DropdownMenuItem(value: Duration(seconds: 15), child: Text('15 Seconds Delay')),
            ],
            onChanged: (val) {
              setState(() => _selectedDelay = val);
            },
          ),
          const SizedBox(height: 16.0),

          // Idempotency Key
          const Text('IDEMPOTENCY KEY (OPTIONAL)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.0)),
          const SizedBox(height: 6.0),
          TextField(
            controller: _idempotencyController,
            decoration: InputDecoration(
              fillColor: const Color(0xFF121212),
              filled: true,
              hintText: 'Enter unique key...',
              contentPadding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
              enabledBorder: OutlineInputBorder(
                borderSide: const BorderSide(color: Colors.black, width: 2.0),
                borderRadius: BorderRadius.circular(4.0),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: const BorderSide(color: Color(0xFF00FF66), width: 2.0),
                borderRadius: BorderRadius.circular(4.0),
              ),
            ),
          ),
          const SizedBox(height: 20.0),

          NeubrutalistButton(
            onPressed: _enqueueJob,
            backgroundColor: const Color(0xFF00FF66),
            child: const Center(
              child: Text(
                'ENQUEUE JOB',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEventLoggerCard({required bool isMobile}) {
    return NeubrutalistCard(
      backgroundColor: const Color(0xFF1E1E1E),
      shadowColor: const Color(0xFFB87DFF),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'EVENT LOGGER',
                  style: TextStyle(
                    fontSize: isMobile ? 15.0 : 18.0,
                    fontWeight: FontWeight.w900,
                    color: const Color(0xFFB87DFF),
                  ),
                ),
              ),
              NeubrutalistButton(
                padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                backgroundColor: const Color(0xFFFE5F55),
                onPressed: () {
                  setState(() => _logs.clear());
                },
                child: const Text(
                  'CLEAR LOGS',
                  style: TextStyle(color: Colors.black, fontSize: 10.0, fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16.0),
          Container(
            height: isMobile ? 250.0 : 350.0,
            padding: const EdgeInsets.all(8.0),
            decoration: BoxDecoration(
              color: const Color(0xFF121212),
              border: Border.all(color: Colors.black, width: 2.0),
              borderRadius: BorderRadius.circular(4.0),
            ),
            child: _logs.isEmpty
                ? const Center(child: Text('No events logged yet.', style: TextStyle(color: Colors.grey)))
                : ListView.builder(
                    itemCount: _logs.length,
                    itemBuilder: (context, index) {
                      final log = _logs[_logs.length - 1 - index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4.0),
                        child: Text(
                          log,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: isMobile ? 10.0 : 11.0,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildJobRow(RelayJob job) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;

    Color statusColor;
    switch (job.status) {
      case JobStatus.pending:
        statusColor = const Color(0xFFFFDE43);
        break;
      case JobStatus.running:
        statusColor = const Color(0xFFB87DFF);
        break;
      case JobStatus.failed:
        statusColor = const Color(0xFFFFB347);
        break;
      case JobStatus.dead:
        statusColor = const Color(0xFFFE5F55);
        break;
      case JobStatus.success:
        statusColor = const Color(0xFF00FF66);
        break;
    }

    final statusBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
      decoration: BoxDecoration(
        color: statusColor,
        border: Border.all(color: Colors.black, width: 1.5),
        borderRadius: BorderRadius.circular(4.0),
      ),
      child: Text(
        job.status.name.toUpperCase(),
        style: const TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.w900,
          fontSize: 10.0,
        ),
      ),
    );

    final actionButtons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (job.status == JobStatus.dead) ...[
          NeubrutalistButton(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            backgroundColor: const Color(0xFF00FF66),
            onPressed: () async {
              await Relay.retry(job.id);
              setState(() {});
            },
            child: const Text(
              'RETRY',
              style: TextStyle(color: Colors.black, fontSize: 10.0, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 8.0),
        ],
        if (job.status == JobStatus.pending ||
            job.status == JobStatus.failed ||
            job.status == JobStatus.dead)
          NeubrutalistButton(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            backgroundColor: const Color(0xFFFE5F55),
            onPressed: () async {
              await Relay.cancel(job.id);
              setState(() {});
            },
            child: const Text(
              'CANCEL',
              style: TextStyle(color: Colors.black, fontSize: 10.0, fontWeight: FontWeight.bold),
            ),
          ),
      ],
    );

    final Widget headerSection;
    if (isMobile) {
      final hasButtons = job.status == JobStatus.pending ||
          job.status == JobStatus.failed ||
          job.status == JobStatus.dead;
      headerSection = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              statusBadge,
              const SizedBox(width: 8.0),
              Expanded(
                child: Text(
                  job.jobType,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.0),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (hasButtons) ...[
            const SizedBox(height: 8.0),
            actionButtons,
          ],
        ],
      );
    } else {
      headerSection = Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                statusBadge,
                const SizedBox(width: 8.0),
                Flexible(
                  child: Text(
                    job.jobType,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.0),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          actionButtons,
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(12.0),
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        border: Border.all(color: Colors.black, width: 2.0),
        borderRadius: BorderRadius.circular(6.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          headerSection,
          const SizedBox(height: 8.0),
          Text(
            'Job ID: ${job.id}',
            style: const TextStyle(fontSize: 11.0, color: Colors.grey, fontFamily: 'monospace'),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4.0),
          // Use Wrap instead of Row so metadata flows to next line on narrow screens
          Wrap(
            spacing: 12.0,
            runSpacing: 4.0,
            children: [
              Text(
                'Priority: ${job.priority.name.toUpperCase()}',
                style: const TextStyle(fontSize: 12.0, fontWeight: FontWeight.bold),
              ),
              Text(
                'Retries: ${job.retries}',
                style: const TextStyle(fontSize: 12.0),
              ),
              if (job.nextRetryAt != null)
                Text(
                  'Next attempt: ${job.nextRetryAt!.toLocal().toString().substring(11, 19)}',
                  style: const TextStyle(fontSize: 12.0, color: Color(0xFFFFDE43)),
                ),
              if (job.idempotencyKey != null)
                Text(
                  'Key: ${job.idempotencyKey}',
                  style: const TextStyle(fontSize: 12.0, color: Color(0xFFB87DFF)),
                ),
            ],
          ),
          if (job.lastError != null) ...[
            const SizedBox(height: 8.0),
            Container(
              padding: const EdgeInsets.all(8.0),
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E1E),
                border: Border.all(color: const Color(0xFFFE5F55), width: 1.5),
                borderRadius: BorderRadius.circular(4.0),
              ),
              child: Text(
                'Error: ${job.lastError}',
                style: const TextStyle(
                  color: Color(0xFFFE5F55),
                  fontSize: 11.0,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class NeubrutalistCard extends StatelessWidget {
  final Widget child;
  final Color backgroundColor;
  final Color shadowColor;
  final double borderWidth;
  final double shadowOffset;
  final double borderRadius;
  final EdgeInsetsGeometry padding;

  const NeubrutalistCard({
    super.key,
    required this.child,
    this.backgroundColor = const Color(0xFF1E1E1E),
    this.shadowColor = const Color(0xFF00FF66),
    this.borderWidth = 3.0,
    this.shadowOffset = 5.0,
    this.borderRadius = 8.0,
    this.padding = const EdgeInsets.all(16.0),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: shadowColor,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Transform.translate(
        offset: Offset(-shadowOffset, -shadowOffset),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: backgroundColor,
            border: Border.all(color: Colors.black, width: borderWidth),
            borderRadius: BorderRadius.circular(borderRadius),
          ),
          child: child,
        ),
      ),
    );
  }
}

class NeubrutalistButton extends StatefulWidget {
  final Widget child;
  final VoidCallback onPressed;
  final Color backgroundColor;
  final Color shadowColor;
  final double borderRadius;
  final EdgeInsetsGeometry padding;

  const NeubrutalistButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.backgroundColor = const Color(0xFF00FF66),
    this.shadowColor = Colors.black,
    this.borderRadius = 8.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
  });

  @override
  State<NeubrutalistButton> createState() => _NeubrutalistButtonState();
}

class _NeubrutalistButtonState extends State<NeubrutalistButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final double offset = _isPressed ? 0.0 : 4.0;
    return GestureDetector(
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) {
        setState(() => _isPressed = false);
        widget.onPressed();
      },
      onTapCancel: () => setState(() => _isPressed = false),
      child: Container(
        decoration: BoxDecoration(
          color: widget.shadowColor,
          borderRadius: BorderRadius.circular(widget.borderRadius),
        ),
        child: Transform.translate(
          offset: Offset(-offset, -offset),
          child: Container(
            padding: widget.padding,
            decoration: BoxDecoration(
              color: widget.backgroundColor,
              border: Border.all(color: Colors.black, width: 3.0),
              borderRadius: BorderRadius.circular(widget.borderRadius),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
