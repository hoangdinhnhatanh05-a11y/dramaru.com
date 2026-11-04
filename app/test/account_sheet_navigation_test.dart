import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'package:phim_ngan_ai/src/pages/start_gate.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _NavigationObserver extends NavigatorObserver {
  final popped = <Route<dynamic>>[];

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    popped.add(route);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(appLocale);
  const toast = MethodChannel('PonnamKarthik/fluttertoast');
  var userNumber = 0;
  Completer<void>? walletResponse;
  var walletRequested = false;
  final requests = <String>[];
  final messages = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(toast,
        (call) async {
      messages.add((call.arguments as Map)['msg'] as String);
      return true;
    });
    await Supabase.initialize(
      url: 'https://auth.example.test',
      publishableKey: 'test-public-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        authFlowType: AuthFlowType.implicit,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        requests.add(request.url.path);
        Object response;
        switch (request.url.path) {
          case '/auth/v1/otp':
            expect(jsonDecode(request.body)['create_user'], isTrue,
                reason: 'New email addresses must be able to register');
            response = <String, dynamic>{};
          case '/auth/v1/verify':
          case '/auth/v1/token':
            final id = 'viewer-${++userNumber}';
            response = {
              'access_token':
                  '${base64Url.encode(utf8.encode('{"alg":"HS256"}'))}.'
                      '${base64Url.encode(utf8.encode(jsonEncode({
                    'sub': id,
                    'exp': 4102444800
                  })))}.'
                      'test-signature',
              'refresh_token': 'test-refresh-token',
              'token_type': 'bearer',
              'expires_in': 3600,
              'user': {
                'id': id,
                'email': 'viewer@example.test',
                'aud': 'authenticated',
                'created_at': '2026-11-01T00:00:00Z',
                'email_confirmed_at': '2026-11-01T00:00:00Z',
                'app_metadata': <String, dynamic>{},
                'user_metadata': <String, dynamic>{},
              },
            };
          case '/rest/v1/rpc/get_my_wallet':
            walletRequested = true;
            await walletResponse?.future;
            response = {'coins': 110, 'is_vip': false};
          case '/rest/v1/rpc/get_my_consents':
            response = <Object>[];
          default:
            throw StateError('Unexpected request: ${request.url.path}');
        }
        return http.Response(jsonEncode(response), 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
    await consent.load();
    await consent.start();
    account.bindAuth();
  });

  setUp(() {
    walletResponse = null;
    walletRequested = false;
    requests.clear();
    messages.clear();
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(toast, null);
  });

  test('wallet refresh survives a delayed identity notification', () async {
    await account.verifyLoginCode('viewer@example.test', '123456');
    // Auth already has the new session while the account listener still has
    // the previous identity, as can happen immediately after OTP verification.
    account.identity.value = 'previous-viewer';
    final refresh = account.refreshWallet();
    account.bindAuth();
    await refresh;
    expect(account.identity.value, account.userId);
    expect(account.coins, 110);
  });

  Future<(GlobalKey<NavigatorState>, _NavigationObserver)> openSheet(
      WidgetTester tester,
      {bool withStartGate = true}) async {
    final navigator = GlobalKey<NavigatorState>();
    final observer = _NavigationObserver();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [observer],
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Column(children: [
          const Text('Home remains visible'),
          if (withStartGate) const Expanded(child: StartGate()),
          Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showAccountSheet(context, AccountSheetMode.login),
              child: const Text('Open login'),
            ),
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open login'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('account-email')), 'viewer@example.test');
    return (navigator, observer);
  }

  Future<void> enterCode(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('account-code')), '123456');
    await tester.pump();
  }

  void expectHome(WidgetTester tester, _NavigationObserver observer) {
    expect(messages, contains(l10n.accountSignedIn),
        reason: 'Login must complete successfully; requests: $requests');
    expect(tester.takeException(), isNull);
    expect(find.text('Home remains visible'), findsOneWidget);
    expect(observer.popped, hasLength(1));
    expect(observer.popped.single, isA<ModalBottomSheetRoute<bool>>());
    expect(find.byKey(const Key('account-code')), findsNothing);
  }

  testWidgets(
      'fast email login cannot pop home after StartGate closes the sheet',
      (tester) async {
    final (_, observer) = await openSheet(tester);
    await enterCode(tester);
    await tester.pumpAndSettle();
    expect(walletRequested, isTrue);
    expectHome(tester, observer);
  });

  testWidgets('password login also keeps home after the identity changes',
      (tester) async {
    final (_, observer) = await openSheet(tester);
    await tester.tap(find.text(l10n.accountUsePassword));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('account-password')), 'test-password');
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    expect(walletRequested, isTrue);
    expectHome(tester, observer);
  });

  testWidgets(
      'login still dismisses its own sheet when it is the current route',
      (tester) async {
    final (_, observer) = await openSheet(tester, withStartGate: false);
    await enterCode(tester);
    await tester.pumpAndSettle();
    expectHome(tester, observer);
  });

  testWidgets('late login completion cannot close a newly opened route',
      (tester) async {
    walletResponse = Completer<void>();
    final (navigator, observer) = await openSheet(tester);
    await enterCode(tester);
    expect(walletRequested, isTrue);
    // The login sheet is still mounted while its reverse transition runs.
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('New page'))));
    walletResponse!.complete();
    await tester.pumpAndSettle();
    expect(messages, contains(l10n.accountSignedIn));
    expect(tester.takeException(), isNull);
    expect(find.text('New page'), findsOneWidget);
    expect(observer.popped, hasLength(1));
  });
}
