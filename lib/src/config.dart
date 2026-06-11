import 'package:drift/drift.dart';

enum RelayLogLevel {
  none,
  debug,
  info,
  warning,
  error,
}

enum BackoffType {
  fixed,
  linear,
  exponential,
}

class BackoffStrategy {
  final BackoffType type;
  final Duration base;
  final Duration? maxDelay;

  const BackoffStrategy._({
    required this.type,
    required this.base,
    this.maxDelay,
  });

  factory BackoffStrategy.fixed(Duration duration) {
    return BackoffStrategy._(
      type: BackoffType.fixed,
      base: duration,
    );
  }

  factory BackoffStrategy.linear({required Duration base}) {
    return BackoffStrategy._(
      type: BackoffType.linear,
      base: base,
    );
  }

  factory BackoffStrategy.exponential({
    Duration base = const Duration(seconds: 2),
    Duration? maxDelay,
  }) {
    return BackoffStrategy._(
      type: BackoffType.exponential,
      base: base,
      maxDelay: maxDelay,
    );
  }

  Duration getDelayForAttempt(int attempt) {
    if (attempt <= 0) return Duration.zero;
    Duration calculated;
    switch (type) {
      case BackoffType.fixed:
        calculated = base;
        break;
      case BackoffType.linear:
        calculated = base * attempt;
        break;
      case BackoffType.exponential:
        // attempt starts at 1, so:
        // attempt 1: base * 2^0 = base
        // attempt 2: base * 2^1 = base * 2
        // attempt 3: base * 2^2 = base * 4
        final factor = 1 << (attempt - 1);
        calculated = base * factor;
        break;
    }
    if (maxDelay != null && calculated > maxDelay!) {
      return maxDelay!;
    }
    return calculated;
  }
}

class RelayConfig {
  final int maxRetries;
  final BackoffStrategy retryBackoff;
  final int maxConcurrentJobs;
  final Duration connectivityCheckInterval;
  final String dbName;
  final RelayLogLevel logLevel;
  
  // Custom query executor/connection mainly for testing
  final QueryExecutor? databaseConnection;

  RelayConfig({
    this.maxRetries = 3,
    BackoffStrategy? retryBackoff,
    this.maxConcurrentJobs = 1,
    this.connectivityCheckInterval = const Duration(seconds: 5),
    this.dbName = 'relay_queue',
    this.logLevel = RelayLogLevel.none,
    this.databaseConnection,
  }) : retryBackoff = retryBackoff ?? BackoffStrategy.exponential();
}
