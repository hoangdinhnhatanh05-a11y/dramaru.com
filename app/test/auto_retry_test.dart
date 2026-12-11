// A failed load tries again by itself: on a timer, when a network comes
// back and when the app returns to the foreground (Play review, 1.2.0).
//   flutter test test/auto_retry_test.dart
import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:phim_ngan_ai/src/service/auto_retry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late StreamController<List<ConnectivityResult>> network;
  late int retries;
  late AutoRetry autoRetry;

  AutoRetry create({int maxTimedTries = AutoRetry.defaultMaxTimedTries}) =>
      autoRetry = AutoRetry(
        retry: () => retries++,
        delays: const [
          Duration(seconds: 1),
          Duration(seconds: 2),
          Duration(seconds: 4),
        ],
        maxTimedTries: maxTimedTries,
        connectivity: network.stream,
      );

  setUp(() {
    network = StreamController<List<ConnectivityResult>>.broadcast();
    retries = 0;
  });

  tearDown(() async {
    autoRetry.dispose();
    await network.close();
  });

  testWidgets('timed tries follow the pauses and repeat the last one',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    create();

    autoRetry.failed();
    expect(autoRetry.pending, isTrue);
    await tester.pump(const Duration(milliseconds: 999));
    expect(retries, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(retries, 1);

    autoRetry.failed();
    await tester.pump(const Duration(seconds: 2));
    expect(retries, 2);

    autoRetry.failed();
    await tester.pump(const Duration(seconds: 4));
    expect(retries, 3);

    // past the list the last pause repeats
    autoRetry.failed();
    await tester.pump(const Duration(seconds: 3));
    expect(retries, 3);
    await tester.pump(const Duration(seconds: 1));
    expect(retries, 4);
  });

  testWidgets('a try that works stops the retries', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    create();

    autoRetry.failed();
    autoRetry.succeeded();
    expect(autoRetry.pending, isFalse);
    await tester.pump(const Duration(minutes: 5));
    expect(retries, 0);

    // a network change with nothing pending does not load again
    network.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(retries, 0);
  });

  testWidgets('timed tries stop after the limit, a new network still retries',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    create(maxTimedTries: 2);

    for (var i = 0; i < 3; i++) {
      autoRetry.failed();
      await tester.pump(const Duration(seconds: 10));
    }
    expect(retries, 2);
    expect(autoRetry.pending, isTrue);

    network.add([ConnectivityResult.mobile]);
    await tester.pump();
    expect(retries, 3);

    // that try restarted the pauses: timed tries run again
    autoRetry.failed();
    await tester.pump(const Duration(seconds: 1));
    expect(retries, 4);
  });

  testWidgets('network back retries at once, losing it does not',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    create();

    autoRetry.failed();
    network.add([ConnectivityResult.none]);
    await tester.pump();
    expect(retries, 0);

    network.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(retries, 1);

    // the timer of the failed try was replaced by the immediate one
    await tester.pump(const Duration(seconds: 1));
    expect(retries, 1);
  });

  testWidgets('in the background the timer waits for the app to come back',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    create();

    autoRetry.failed();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 1));
    expect(retries, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(retries, 1);
  });

  testWidgets('dispose cancels the planned try', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    create();

    autoRetry.failed();
    autoRetry.dispose();
    await tester.pump(const Duration(seconds: 10));
    network.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(retries, 0);
  });

  test('connection errors are told apart from server answers', () {
    expect(isConnectionError(TimeoutException('no answer')), isTrue);
    expect(isConnectionError(const SocketException('Network unreachable')),
        isTrue);
    expect(isConnectionError(http.ClientException('Connection reset')), isTrue);
    expect(isConnectionError(const HandshakeException('bad record')), isTrue);
    expect(
        isConnectionError(const PostgrestException(message: 'boom', code: '500')),
        isFalse);
    expect(isConnectionError(const FormatException('bad json')), isFalse);
  });
}
