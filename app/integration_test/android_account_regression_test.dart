// Run through backend/tests/android-account-regression.mjs on dramaru_test.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/profile_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/progress_sync.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/service/store_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const email = String.fromEnvironment('REGRESSION_EMAIL');
  const title = String.fromEnvironment('REGRESSION_TITLE');
  const drama = String.fromEnvironment('REGRESSION_DRAMA');
  final messages = <String>{};

  Future<String> readCode() async {
    final client = HttpClient();
    Future<dynamic> get(String path) async {
      final response = await (await client
              .getUrl(Uri.parse('http://10.0.2.2:54324/api/v1$path')))
          .close();
      return jsonDecode(await response.transform(utf8.decoder).join());
    }

    try {
      for (var attempt = 0; attempt < 80; attempt++) {
        final list = await get(
            '/search?query=${Uri.encodeQueryComponent('to:"$email"')}');
        for (final message in list['messages'] as List) {
          final id = message['ID'] as String;
          if (messages.contains(id)) continue;
          final body = await get('/message/$id');
          final code =
              RegExp(r'\b(\d{6})\b').firstMatch(body['Text'] as String);
          if (code != null) {
            messages.add(id);
            return code[1]!;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw StateError('No OTP reached the local test mailbox');
    } finally {
      client.close();
    }
  }

  Future<void> emailLogin(WidgetTester tester) async {
    await tapTab(tester, l10n.tabProfile);
    final signIn = find.byKey(const Key('guest-sign-in')).hitTestable();
    await pumpUntil(tester, () => visible(signIn),
        reason: 'profile tab animation finished and sign-in accepts taps');
    await tester.tap(signIn);
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('account-email'))),
        reason: 'email login / registration');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('account-email')), email);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('account-code'))),
        reason: 'OTP sent for new or existing email');
    await tester.enterText(
        find.byKey(const Key('account-code')), await readCode());
    await pumpUntil(tester, () => account.isRegistered,
        reason: 'verified email session');
    await waitForHome(tester);
    await tester.pump(const Duration(seconds: 1));
    // Account changes can finish rendering before the asynchronous reward popup.
    final claim = find.byKey(const Key('checkin-claim')).hitTestable();
    if (visible(claim)) {
      await pumpUntil(tester,
          () => tester.widget<FilledButton>(claim.first).onPressed != null,
          reason: 'registered reward ready');
      await tester.tap(claim.first);
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(BottomNavigationBar), findsOneWidget,
        reason: 'login must preserve home instead of leaving a black screen');
    expect(find.byKey(const Key('account-code')), findsNothing);
  }

  testWidgets(
      'Android account, guest access, logout and inline unlocking regressions',
      (tester) async {
    expect(Platform.isAndroid, isTrue);
    expect(supabaseUrl, 'http://10.0.2.2:54321');
    expect(email, startsWith('android-regression-'));
    await app.main();
    await waitForHome(tester);
    expect(account.isAnonymous, isTrue);
    debugPrint('ANDROID_REGRESSION_USER=${account.userId}');
    await tapTab(tester, l10n.tabProfile);
    expect(find.byKey(const Key('guest-sign-in')), findsOneWidget);
    expect(find.byKey(const Key('profile-coins')), findsNothing);
    expect(find.byKey(const Key('profile-vip')), findsNothing);
    expect(find.byKey(const Key('checkin-claim')), findsNothing);
    expect(find.text(l10n.profileSave), findsNothing);
    expect(find.text(l10n.menuDeleteAccount), findsNothing);
    expect(account.coins, 0);
    await expectLater(library.claimCheckin(), throwsStateError);
    await expectLater(library.toggleFavorite(drama), throwsStateError);
    await progressSync.save(account.userId!, drama, 1, 15);
    expect(progressSync.queue.pending(drama), isNull);
    debugFeatureOptionsOverride = const AppFeatureOptions(purchases: true);
    expect(
        await store.buy(StoreProduct.fromJson({
          'id': 'vip_month',
          'kind': 'vip',
          'title': 'Test VIP',
        })),
        PurchaseResult.accountRequired);
    debugFeatureOptionsOverride = null;
    debugPrint('ANDROID_REGRESSION_PASS guest restrictions');

    await emailLogin(tester);
    final member = account.userId!;
    debugPrint('ANDROID_REGRESSION_USER=$member');
    final savedCoins = account.coins;
    expect(savedCoins, greaterThan(0));
    await tapTab(tester, l10n.tabProfile);
    // deletion is a request in the profile; nothing is deleted at once
    await tester.dragUntilVisible(find.text(l10n.menuDeleteAccount),
        find.byType(ListView), const Offset(0, -300));
    expect(find.text(l10n.menuDeleteAccount), findsOneWidget);
    expect(find.text(l10n.menuWithdrawConsent), findsNothing);
    await signOut(tester);
    await waitForHome(tester);
    debugPrint('ANDROID_REGRESSION_USER=${account.userId}');
    expect(account.isAnonymous, isTrue);
    expect(account.coins, 0);
    await emailLogin(tester);
    expect(account.userId, member);
    expect(account.coins, savedCoins);
    debugPrint(
        'ANDROID_REGRESSION_PASS email signup, login, logout and home retained');

    final quote = await Request.rpc('get_unlock_quote', {'p_drama_id': drama});
    final price = quote['episode_price'] as int;
    final before = account.coins;
    await openDramaBySearch(tester, title);
    await pumpUntil(
        tester, () => visible(find.text(l10n.unlockThisEpisode(price))),
        reason: 'inline price on locked episode');
    await tester.pump(const Duration(seconds: 1));
    expect(account.coins, before);
    expect(find.byType(SimpleDialog), findsNothing);
    expect(anyVideoPlaying(), isFalse);
    await tester.tap(find.byKey(const Key('vip-access-open')));
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('vip-access-sheet'))),
        reason: 'VIP access options');
    expect(account.coins, before);
    await tester.ensureVisible(find.byKey(const Key('vip-access-close')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('vip-access-close')));
    await pumpUntil(
        tester, () => !visible(find.byKey(const Key('vip-access-sheet'))),
        reason: 'return to the inline unlock button');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('coin-unlock-open')));
    await pumpUntil(tester, () => account.coins == before - price,
        reason: 'exactly one coin debit');
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'Android plays unlocked episode');
    expect(find.byType(SimpleDialog), findsNothing);
    await tester.tap(find.byKey(const Key('player-back')));
    await closeSearch(tester);
    await openDramaBySearch(tester, title);
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'unlocked episode opens again');
    expect(account.coins, before - price);
    debugPrint(
        'ANDROID_REGRESSION_PASS inline unlock, single debit and playback');
    await tester.tap(find.byKey(const Key('player-back')));
    await closeSearch(tester);
    await tapTab(tester, l10n.tabProfile);
    await pumpUntil(tester, () => visible(find.byType(ProfilePage)),
        reason: 'profile restored');
    expect(find.text(l10n.deleteForever), findsNothing);
    expect(tester.takeException(), isNull);
    await reminders.bindUser(null);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
