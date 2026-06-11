import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

abstract class ConnectivityMonitor {
  Stream<bool> get onConnectivityChanged;
  Future<bool> get isConnected;
}

class RealConnectivityMonitor implements ConnectivityMonitor {
  final Connectivity _connectivity = Connectivity();

  @override
  Stream<bool> get onConnectivityChanged {
    // connectivity_plus versions vary in whether they return ConnectivityResult or List<ConnectivityResult>
    return _connectivity.onConnectivityChanged.map((result) {
      return _hasConnection(result);
    });
  }

  @override
  Future<bool> get isConnected async {
    final result = await _connectivity.checkConnectivity();
    return _hasConnection(result);
  }

  bool _hasConnection(dynamic result) {
    if (result is List) {
      return result.any((r) => r != ConnectivityResult.none);
    } else if (result is ConnectivityResult) {
      return result != ConnectivityResult.none;
    }
    return false;
  }
}

class MockConnectivityMonitor implements ConnectivityMonitor {
  bool _isConnected;
  final StreamController<bool> _controller = StreamController<bool>.broadcast();

  MockConnectivityMonitor({bool initialConnection = true}) : _isConnected = initialConnection;

  @override
  Stream<bool> get onConnectivityChanged => _controller.stream;

  @override
  Future<bool> get isConnected async => _isConnected;

  void setConnected(bool value) {
    if (_isConnected != value) {
      _isConnected = value;
      _controller.add(value);
    }
  }

  void dispose() {
    _controller.close();
  }
}
