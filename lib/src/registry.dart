class JobHandlerInfo<T> {
  final Future<void> Function(T payload) handler;
  final T Function(Map<String, dynamic> json) fromJson;

  JobHandlerInfo({
    required this.handler,
    required this.fromJson,
  });

  Future<void> execute(Map<String, dynamic> json) async {
    final payload = fromJson(json);
    await handler(payload);
  }
}

class HandlerRegistry {
  final Map<String, JobHandlerInfo<dynamic>> _handlers = {};

  void register<T>({
    required String jobType,
    required Future<void> Function(T payload) handler,
    required T Function(Map<String, dynamic> json) fromJson,
  }) {
    _handlers[jobType] = JobHandlerInfo<T>(
      handler: handler,
      fromJson: fromJson,
    );
  }

  bool hasHandler(String jobType) => _handlers.containsKey(jobType);

  JobHandlerInfo<dynamic>? getHandler(String jobType) => _handlers[jobType];

  Future<void> execute(String jobType, Map<String, dynamic> json) async {
    final handlerInfo = _handlers[jobType];
    if (handlerInfo == null) {
      throw Exception('No handler registered for job type: $jobType');
    }
    await handlerInfo.execute(json);
  }
}
