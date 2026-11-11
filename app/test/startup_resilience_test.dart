import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/timeout_http_client.dart';
import 'package:phim_ngan_ai/src/widgets/startup_failed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(appLocale);

  test('a server that never answers fails instead of hanging', () async {
    final never = Completer<http.Response>();
    final client = TimeoutHttpClient(
        inner: MockClient((_) => never.future),
        timeout: const Duration(milliseconds: 50));
    await expectLater(client.get(Uri.parse('https://api.example.test/rest')),
        throwsA(isA<TimeoutException>()));
  });

  test('answers in time pass through untouched', () async {
    final client = TimeoutHttpClient(
        inner: MockClient((_) async => http.Response('ok', 200)),
        timeout: const Duration(seconds: 5));
    final response = await client.get(Uri.parse('https://api.example.test'));
    expect(response.statusCode, 200);
    expect(response.body, 'ok');
  });

  testWidgets('a failed startup shows a Russian message and retries',
      (tester) async {
    var retries = 0;
    await tester.pumpWidget(StartupFailedApp(onRetry: () => retries++));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('startup-failed')), findsOneWidget);
    expect(find.text(l10n.startupFailed), findsOneWidget);
    await tester.tap(find.text(l10n.retry));
    expect(retries, 1);
  });
}
