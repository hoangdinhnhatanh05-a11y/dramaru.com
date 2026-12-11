import 'dart:async';
import 'dart:io' show HandshakeException, HttpException, SocketException;
import 'dart:math' show min;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

// A load that failed (offline, the server out of reach, a timeout) is tried
// again without waiting for «Повторить»: after a growing pause, as soon as a
// network comes back and when the app returns to the foreground. Play review
// rejected 1.2.0 (Broken Functionality) because a home tab stayed on its
// error after the reviewer's device lost the connection for a moment.
//
// The owner calls [failed] or [succeeded] after every try and must make
// [retry] ignore calls while a try is already running.
class AutoRetry with WidgetsBindingObserver {
  AutoRetry({
    required this.retry,
    this.delays = defaultDelays,
    this.maxTimedTries = defaultMaxTimedTries,
    Stream<List<ConnectivityResult>>? connectivity,
  }) {
    WidgetsBinding.instance.addObserver(this);
    _connectivity = (connectivity ?? Connectivity().onConnectivityChanged)
        .listen(_onConnectivity, onError: (Object _) {});
  }

  // pauses before the 1st, 2nd... timed try; the last one repeats
  static const defaultDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  // after these (about 3 minutes) only a network change or the app coming
  // back to the foreground tries again: a server that keeps refusing is not
  // asked every 30 s for as long as the screen stays open
  static const defaultMaxTimedTries = 8;

  final VoidCallback retry;
  final List<Duration> delays;
  final int maxTimedTries;

  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  Timer? _timer;
  int _timedTries = 0;
  bool _pending = false;
  bool _disposed = false;

  // the last try failed and none has worked since
  bool get pending => _pending;

  // the last try failed: plans the next timed one
  void failed() {
    if (_disposed) {
      return;
    }
    _pending = true;
    _timer?.cancel();
    _timer = null;
    if (_timedTries >= maxTimedTries) {
      return;
    }
    final delay = delays[min(_timedTries, delays.length - 1)];
    _timedTries++;
    _timer = Timer(delay, _onTimer);
  }

  // a try worked: nothing is left to retry
  void succeeded() {
    _pending = false;
    _timedTries = 0;
    _timer?.cancel();
    _timer = null;
  }

  void _onTimer() {
    _timer = null;
    if (_disposed || !_pending) {
      return;
    }
    // in the background the app may have no network access at all; the
    // resumed callback tries again when the viewer comes back
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) {
      return;
    }
    retry();
  }

  // a fresh chance (network back, app back): try now and restart the pauses
  void _retryNow() {
    if (_disposed || !_pending) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    _timedTries = 0;
    retry();
  }

  void _onConnectivity(List<ConnectivityResult> states) {
    if (states.any((s) => s != ConnectivityResult.none)) {
      _retryNow();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _retryNow();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _connectivity?.cancel();
    _connectivity = null;
    WidgetsBinding.instance.removeObserver(this);
  }
}

// The request never got an answer from the server: no network, the server
// out of reach, a broken TLS connection or the client's own timeout. A
// PostgrestException, by contrast, is an answer (an error from the database).
bool isConnectionError(Object error) =>
    error is TimeoutException ||
    error is SocketException ||
    error is HandshakeException ||
    error is HttpException ||
    error is http.ClientException;
