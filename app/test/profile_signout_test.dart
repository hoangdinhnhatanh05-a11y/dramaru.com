import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/profile_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/progress_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MemoryAuthStorage extends GotrueAsyncStorage {
  final _values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _values[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    _values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async => _values.remove(key);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(appLocale);
  const owner = '11111111-1111-4111-8111-111111111111';
  const guest = '22222222-2222-4222-8222-222222222222';
  final requests = <String>[];
  var ownerExists = true;
  var serverVip = false;
  var serverConsent = false;
  Map<String, dynamic>? serverDeletion;
  String? deletionSource;
  Completer<void>? guestResponse;

  Map<String, dynamic> session(String id) => {
        'access_token': '${base64Url.encode(utf8.encode('{"alg":"HS256"}'))}.'
            '${base64Url.encode(utf8.encode(jsonEncode({
              'sub': id,
              'exp': 4102444800
            })))}.'
            'test-signature',
        'refresh_token': 'test-refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': id,
          'email': id == owner ? 'viewer@example.test' : '',
          'is_anonymous': id == guest,
          'aud': 'authenticated',
          'created_at': '2026-11-01T00:00:00Z',
          'email_confirmed_at': '2026-11-01T00:00:00Z',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
        },
      };

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('PonnamKarthik/fluttertoast'), (_) async => true);
    debugFeatureOptionsOverride = const AppFeatureOptions(
        dailyRewards: false, coinWallet: false, purchases: false);
    await Supabase.initialize(
      url: 'https://auth.example.test',
      publishableKey: 'test-public-key',
      authOptions: FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          pkceAsyncStorage: _MemoryAuthStorage(),
          localStorage: const EmptyLocalStorage()),
      httpClient: MockClient((request) async {
        requests.add(request.url.path);
        Object? response;
        switch (request.url.path) {
          case '/auth/v1/token':
            if (!ownerExists) throw StateError('The saved account was deleted');
            response = session(owner);
          case '/auth/v1/logout':
            response = <String, dynamic>{};
          case '/auth/v1/signup':
            await guestResponse?.future;
            response = session(guest);
          case '/rest/v1/rpc/get_my_wallet':
            response = {
              'coins': 110,
              'is_vip': serverVip,
              if (serverVip) 'vip_until': '2027-01-01T00:00:00Z',
            };
          case '/rest/v1/rpc/get_my_consents':
            response = [
              if (serverConsent)
                {
                  'consent_type': consentPdProcessing,
                  'document_version': 'test-version',
                  'granted': true,
                },
            ];
          case '/rest/v1/rpc/delete_my_account':
            ownerExists = false;
            response = <String, dynamic>{};
          case '/rest/v1/rpc/get_my_account_deletion':
            response = serverDeletion;
          case '/rest/v1/rpc/request_account_deletion':
            deletionSource = (jsonDecode(request.body) as Map)['p_source'];
            response = serverDeletion ??= {
              'status': 'pending',
              'requested_at': '2026-11-11T00:00:00Z',
              'due_at': '2026-12-11T00:00:00Z',
            };
          case '/rest/v1/rpc/cancel_account_deletion':
            serverDeletion = null;
            response = null;
          default:
            throw StateError('Unexpected request: ${request.url.path}');
        }
        return http.Response(jsonEncode(response), 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
    await consent.load();
    account.bindAuth();
  });

  setUp(() async {
    ownerExists = true;
    serverVip = false;
    serverConsent = false;
    serverDeletion = null;
    deletionSource = null;
    guestResponse = null;
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'viewer@example.test', password: 'test-password');
    requests.clear();
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
    debugFeatureOptionsOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('PonnamKarthik/fluttertoast'), null);
  });

  Future<void> openProfile(WidgetTester tester) async {
    await tester.pumpWidget(GlobalLoaderOverlay(
      overlayWidgetBuilder: (_) => const Center(child: Text('Account busy')),
      child: MaterialApp(
        locale: appLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          // StartGate also replaces account-owned screens when identity changes.
          body: ValueListenableBuilder<String?>(
            valueListenable: account.identity,
            builder: (_, id, __) => ProfilePage(key: ValueKey(id)),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openSignout(WidgetTester tester) async {
    await openProfile(tester);
    await tester.ensureVisible(find.text(l10n.menuSignOut));
    await tester.tap(find.text(l10n.menuSignOut));
    await tester.pumpAndSettle();
    expect(find.text(l10n.signOutTitle), findsOneWidget);
    expect(find.text(l10n.deleteAccountTitle), findsNothing);
  }

  testWidgets('profile logout keeps the saved account and allows login again',
      (tester) async {
    await openSignout(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.menuSignOut));
    await tester.pumpAndSettle();
    expect(requests, contains('/auth/v1/logout'));
    expect(requests, isNot(contains('/rest/v1/rpc/delete_my_account')));
    expect(ownerExists, isTrue);
    expect(account.isAnonymous, isTrue);
    await account.signInWithPassword('viewer@example.test', 'test-password');
    await tester.pumpAndSettle();
    expect(account.userId, owner);
    expect(tester.takeException(), isNull);
  });

  testWidgets('canceling logout neither logs out nor deletes the account',
      (tester) async {
    await openSignout(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(account.userId, owner);
    expect(requests, isNot(contains('/auth/v1/logout')));
    expect(requests, isNot(contains('/rest/v1/rpc/delete_my_account')));
  });

  Future<void> openDeleteDialog(WidgetTester tester) async {
    await openProfile(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text(l10n.menuWithdrawConsent), findsNothing);
    await tester.tap(find.text(l10n.menuDeleteAccount));
    await tester.pumpAndSettle();
    expect(find.text(l10n.deleteAccountTitle), findsOneWidget);
    expect(
        find.text(l10n.deleteAccountRequestBody(
            'viewer@example.test',
            hasCoinFeatures
                ? l10n.deleteAccountData
                : l10n.deleteAccountDataReader)),
        findsOneWidget);
  }

  testWidgets(
      'profile deletion files a request, keeps the account and can be canceled',
      (tester) async {
    await openDeleteDialog(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.menuDeleteAccount));
    await tester.pumpAndSettle();
    expect(requests, contains('/rest/v1/rpc/request_account_deletion'));
    expect(requests, isNot(contains('/rest/v1/rpc/delete_my_account')));
    expect(deletionSource, 'android');
    // the request does not sign out or delete anything on the device
    expect(account.userId, owner);
    expect(ownerExists, isTrue);
    expect(find.text(l10n.menuDeleteAccount), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, 1200));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deletion-pending')), findsOneWidget);
    expect(
        find.text(
            l10n.deletionPendingBody(DateTime.utc(2026, 12, 11).toLocal())),
        findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('deletion-cancel')));
    await tester.tap(find.byKey(const Key('deletion-cancel')));
    await tester.pumpAndSettle();
    expect(requests, contains('/rest/v1/rpc/cancel_account_deletion'));
    expect(serverDeletion, isNull);
    expect(find.byKey(const Key('deletion-pending')), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text(l10n.menuDeleteAccount), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('canceling the deletion dialog files nothing', (tester) async {
    await openDeleteDialog(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(requests, isNot(contains('/rest/v1/rpc/request_account_deletion')));
    expect(find.byKey(const Key('deletion-pending')), findsNothing);
  });

  testWidgets('a pending deletion from the server is shown on the profile',
      (tester) async {
    serverDeletion = {
      'status': 'pending',
      'requested_at': '2026-11-01T00:00:00Z',
      'due_at': '2026-12-01T00:00:00Z',
    };
    await openProfile(tester);
    expect(find.byKey(const Key('deletion-pending')), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text(l10n.menuDeleteAccount), findsNothing);
  });

  testWidgets(
      'guest profile offers registration without wallet, rewards or saved data',
      (tester) async {
    await account.signOut();
    await openProfile(tester);
    expect(find.byKey(const Key('guest-sign-in')), findsOneWidget);
    expect(find.text(l10n.profileSave), findsNothing);
    expect(find.text(l10n.menuDeleteAccount), findsNothing);
    expect(requests, isNot(contains('/rest/v1/rpc/get_my_account_deletion')));
    expect(find.byKey(const Key('profile-coins')), findsNothing);
    expect(find.byKey(const Key('profile-vip')), findsNothing);
    expect(find.byKey(const Key('checkin-claim')), findsNothing);
    expect(find.byKey(const Key('marketing-switch')), findsNothing);
    expect(find.byKey(const Key('recommendations-switch')), findsNothing);
    expect(account.coins, 0);
    expect(account.isVip, isFalse);
  });

  test('guest services never send rewards, favorites or progress writes',
      () async {
    await account.signOut();
    requests.clear();
    await account.refreshWallet();
    await expectLater(library.toggleFavorite('test-drama'), throwsStateError);
    await expectLater(library.claimCheckin(), throwsStateError);
    await progressSync.save(account.userId!, 'test-drama', 1, 20);
    expect(await library.continueWatching(), isEmpty);
    expect(await library.myList(), isEmpty);
    expect(requests, isEmpty);
  });

  testWidgets(
      'slow logout releases the overlay after the old profile is removed',
      (tester) async {
    guestResponse = Completer<void>();
    await openSignout(tester);
    await tester.tap(find.widgetWithText(TextButton, l10n.menuSignOut));
    await tester.pump();
    expect(account.userId, isNull);
    expect(find.text('Account busy'), findsOneWidget);
    guestResponse!.complete();
    await tester.pumpAndSettle();
    expect(account.isAnonymous, isTrue);
    expect(ownerExists, isTrue);
    expect(requests, isNot(contains('/rest/v1/rpc/delete_my_account')));
    expect(find.text('Account busy'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile syncs server VIP while visible and on returning to app',
      (tester) async {
    serverConsent = true;
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('consent.pd_given', true);
      await consent.debugRestart();
    });
    expect(consent.status, ConsentStatus.given);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    account.startWalletSync();
    addTearDown(account.stopWalletSync);
    await openProfile(tester);
    expect(find.text(l10n.vipInactive), findsOneWidget);

    // The server settles a web purchase while the app stays on Profile.
    serverVip = true;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text(l10n.vipActive), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    requests.clear();
    serverVip = false;
    await tester.pump(const Duration(minutes: 1));
    expect(requests, isNot(contains('/rest/v1/rpc/get_my_wallet')));
    expect(find.text(l10n.vipActive), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    account.stopWalletSync();
    expect(find.text(l10n.vipInactive), findsOneWidget);
  });
}
