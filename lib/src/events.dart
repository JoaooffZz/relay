sealed class RelayEvent {}

class JobSucceeded extends RelayEvent {
  final String jobId;
  final String jobType;

  JobSucceeded({required this.jobId, required this.jobType});
}

class JobFailed extends RelayEvent {
  final String jobId;
  final String jobType;
  final String error;
  final int attempt;

  JobFailed({
    required this.jobId,
    required this.jobType,
    required this.error,
    required this.attempt,
  });
}

class JobDead extends RelayEvent {
  final String jobId;
  final String jobType;

  JobDead({required this.jobId, required this.jobType});
}

class QueueDrained extends RelayEvent {}
