// Home «Выбор редакции» after a failed load (Play review rejected 1.2.0 for
// a tab that stayed on «Не удалось загрузить подборки»): the tab says the
// server is out of reach, loads again by itself and shows that a tap on
// «Повторить» is being handled.
//   flutter test test/home_catalog_retry_test.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/home_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _drama = {
  'drama_id': 'd1',
  'drama_title': 'Первый сериал',
  'tags': ['Драма'],
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(appLocale);
  const connectivity =
      EventChannel('dev.fluttercommunity.plus/connectivity_status');

  // answers get_drama_catalog, one call at a time; null = empty list
  final catalog = <Future<Object?> Function()>[];
  var catalogCalls = 0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockStreamHandler(
        connectivity, MockStreamHandler.inline(onListen: (_, __) {}));
    await Supabase.initialize(
      url: 'https://home.example.test',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        authFlowType: AuthFlowType.implicit,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        Object? response = <Object>[];
        if (path == '/rest/v1/rpc/get_drama_catalog') {
          catalogCalls++;
          response = await catalog.removeAt(0)();
        } else if (!path.startsWith('/rest/v1/rpc/')) {
          throw StateError('Unexpected request: $path');
        }
        return http.Response(jsonEncode(response ?? <Object>[]), 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
    binding.defaultBinaryMessenger.setMockStreamHandler(connectivity, null);
  });

  setUp(() {
    catalog.clear();
    catalogCalls = 0;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: HomePage()),
    ));
    await tester.pump();
  }

  Future<Object?> unreachable() async =>
      throw http.ClientException('Connection closed before full header');

  testWidgets('offline: says so and loads by itself, no tap needed',
      (tester) async {
    catalog
      ..add(unreachable)
      ..add(() async => [_drama]);
    await pumpHome(tester);
    await tester.pump();

    expect(find.byKey(const Key('home-load-failed')), findsOneWidget);
    expect(find.text(l10n.homeOffline), findsOneWidget);
    expect(find.text(l10n.homeAutoRetry), findsOneWidget);
    expect(find.byIcon(Icons.wifi_off), findsOneWidget);
    expect(catalogCalls, 1);

    // the first timed try (2 s) loads the tab
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(catalogCalls, 2);
    expect(find.byKey(const Key('home-load-failed')), findsNothing);
    expect(find.byKey(const Key('home-poster-d1')), findsOneWidget);

    // nothing left to retry
    await tester.pump(const Duration(minutes: 1));
    expect(catalogCalls, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an error from the server keeps the general message',
      (tester) async {
    catalog
      ..add(() async =>
          throw const PostgrestException(message: 'boom', code: '500'))
      ..add(() async => [_drama]);
    await pumpHome(tester);
    await tester.pump();

    expect(find.text(l10n.homeLoadFailed), findsOneWidget);
    expect(find.text(l10n.homeAutoRetry), findsOneWidget);
    expect(find.byIcon(Icons.wifi_off), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('home-poster-d1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('«Повторить» turns into a spinner while the try runs',
      (tester) async {
    final answer = Completer<Object?>();
    catalog
      ..add(unreachable)
      ..add(() => answer.future);
    await pumpHome(tester);
    await tester.pump();
    expect(find.byKey(const Key('home-retry')), findsOneWidget);

    await tester.tap(find.byKey(const Key('home-retry')));
    await tester.pump();
    expect(catalogCalls, 2);
    expect(find.byKey(const Key('home-retry')), findsNothing);
    expect(find.byKey(const Key('home-retrying')), findsOneWidget);
    // the message stays while the try runs, no full-screen flicker
    expect(find.text(l10n.homeOffline), findsOneWidget);

    // the timed try does not start a second request meanwhile
    await tester.pump(const Duration(seconds: 3));
    expect(catalogCalls, 2);

    answer.complete([_drama]);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('home-poster-d1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
