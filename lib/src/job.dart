enum JobPriority {
  low,
  normal,
  high,
}

enum JobStatus {
  pending,
  running,
  success,
  failed,
  dead,
}

class RelayJob {
  final String id;
  final String jobType;
  final Map<String, dynamic> payload;
  final JobPriority priority;
  final JobStatus status;
  final int retries;
  final String? lastError;
  final DateTime? nextRetryAt;
  final String? idempotencyKey;
  final DateTime createdAt;
  final DateTime updatedAt;

  RelayJob({
    required this.id,
    required this.jobType,
    required this.payload,
    required this.priority,
    required this.status,
    required this.retries,
    this.lastError,
    this.nextRetryAt,
    this.idempotencyKey,
    required this.createdAt,
    required this.updatedAt,
  });
}

class RelaySnapshot {
  final int pending;
  final int running;
  final int failed;
  final int dead;
  final List<RelayJob> jobs;

  const RelaySnapshot({
    required this.pending,
    required this.running,
    required this.failed,
    required this.dead,
    required this.jobs,
  });
}
