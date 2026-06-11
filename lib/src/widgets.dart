import 'dart:async';
import 'package:flutter/material.dart';
import 'package:relay_job_queue/relay_job_queue.dart';

class RelayJobBuilder extends StatefulWidget {
  final String jobId;
  final Widget Function(BuildContext context, RelayJob? job) builder;

  const RelayJobBuilder({
    super.key,
    required this.jobId,
    required this.builder,
  });

  @override
  State<RelayJobBuilder> createState() => _RelayJobBuilderState();
}

class _RelayJobBuilderState extends State<RelayJobBuilder> {
  StreamSubscription<RelaySnapshot>? _snapshotSubscription;
  RelayJob? _job;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant RelayJobBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jobId != widget.jobId) {
      _subscribe();
    }
  }

  void _subscribe() {
    _snapshotSubscription?.cancel();
    _fetchInitialJob();

    _snapshotSubscription = Relay.snapshotStream.listen((snapshot) {
      final foundJob = _findJob(snapshot);
      if (mounted) {
        setState(() {
          _job = foundJob;
        });
      }
    });
  }

  Future<void> _fetchInitialJob() async {
    final job = await Relay.find(widget.jobId);
    if (mounted) {
      setState(() {
        _job = job;
      });
    }
  }

  RelayJob? _findJob(RelaySnapshot snapshot) {
    try {
      return snapshot.jobs.firstWhere((j) => j.id == widget.jobId);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _snapshotSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _job);
  }
}
