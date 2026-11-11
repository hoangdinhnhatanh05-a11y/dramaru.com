// Consent to the processing of personal data (152-FZ) on a fresh install:
// the consent screen comes before any account (a guest account is personal
// data too), the consents reach the server log (record_consent), signing in
// records the consent for that account, the newsletter switch of an account
// records a withdrawal at once; a new version of the consent text asks
// again (same account), a lost session gets a new guest with its consent
// recorded:
//   flutter test integration_test/consent_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'dart:io';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';

import 'helpers.dart';

final _version = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('consent before the guest account, sign-in, newsletters',
      (tester) async {
    final source = Platform.isIOS ? 'ios' : 'android';
    // the app name, also on the consent screen
    expect(l10n.appTitle, 'DramaRU');

    await clearAppData();
    app.main();
    await pumpUntil(tester, () => visible(consentPage),
        reason: 'consent screen on first launch');
    // nothing is created before the viewer agrees
    await tester.pump(const Duration(seconds: 1));
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(account.userId, isNull);
    expect(homePosters, findsNothing);

    // «Принять и продолжить» is disabled until the required box is ticked;
    // with the optional newsletter box too
    await acceptConsent(tester, marketing: true);
    await waitForHome(tester);
    final userId = account.userId!;
    expect(account.isAnonymous, isTrue);

    // the server log has both consents of the new guest
    var rows = await consentRowsOf(userId);
    expect(
        rows.where((r) =>
            r['consent_type'] == 'pd_processing' && r['granted'] == true),
        hasLength(1),
        reason: 'pd_processing consent: $rows');
    expect(
        rows.where(
            (r) => r['consent_type'] == 'marketing' && r['granted'] == true),
        hasLength(1),
        reason: 'marketing consent: $rows');
    for (final row in rows) {
      expect(row['source'], source);
      expect(row['document_version'], matches(_version));
    }

    // A guest has no newsletter switch: the profile only asks to sign in.
    // There is no in-app withdrawal of the consent to personal data
    // processing either (deletion request in the profile, or support).
    await openProfileAsGuest(tester);
    final marketingSwitch = find.byKey(const Key('marketing-switch'));
    SwitchListTile tile() => tester.widget<SwitchListTile>(marketingSwitch);
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('guest-sign-in'))),
        reason: 'guest sign-in prompt');
    expect(marketingSwitch, findsNothing);
    expect(find.text(l10n.menuWithdrawConsent), findsNothing);
    expectRussianOnly('guest profile');

    Future<List<Map<String, dynamic>>> rowsWhen(String owner,
        bool Function(List<Map<String, dynamic>> rows) ok, String reason) async {
      for (var i = 0; i < 40; i++) {
        final rows = await consentRowsOf(owner);
        if (ok(rows)) return rows;
        await tester.pump(const Duration(milliseconds: 500));
      }
      fail('timed out waiting for $reason');
    }

    // signing in to an account made on the website: the consent given on
    // this device is recorded for that account too
    final email = 'consent${DateTime.now().millisecondsSinceEpoch}@example.com';
    final memberId = await createEmailAccount(email);
    addTearDown(() => deleteUser(memberId));
    await tester.tap(find.byKey(const Key('guest-sign-in')));
    await pumpUntil(
        tester, () => visible(find.text(l10n.accountSheetTitleLogin)),
        reason: 'login sheet');
    await signInWithEmailCode(tester, email);
    await pumpUntil(tester, () => account.userId == memberId,
        reason: 'signed in to the website account');
    rows = await rowsWhen(
        memberId,
        (rows) => rows.any((r) =>
            r['consent_type'] == 'pd_processing' && r['granted'] == true),
        'pd_processing consent of the account');
    expect(rows.where((r) => r['consent_type'] == 'marketing'), isEmpty,
        reason: 'the guest newsletter choice is not carried over: $rows');

    // the newsletter switch: off for this account; on, then off again
    // records a withdrawal right away
    await pumpUntil(
        tester, () => visible(marketingSwitch) && tile().onChanged != null,
        reason: 'newsletter switch loaded');
    expect(tile().value, isFalse);
    expect(find.text(l10n.menuMarketing), findsOneWidget);
    expectRussianOnly('profile');
    for (final granted in [true, false]) {
      await tester.ensureVisible(marketingSwitch);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(marketingSwitch);
      await pumpUntil(
          tester, () => tile().value == granted && tile().onChanged != null,
          reason: 'newsletter switch ${granted ? 'on' : 'off'} and saved');
      rows = await rowsWhen(
          memberId,
          (rows) =>
              rows.firstWhereOrNull(
                  (r) => r['consent_type'] == 'marketing')?['granted'] ==
              granted,
          'latest marketing record granted=$granted');
      expect(
          rows.firstWhere((r) => r['consent_type'] == 'marketing')['source'],
          source);
    }
    final newUserId = memberId;
    // the first guest of this device is no longer used
    await deleteUser(userId);

    // the website publishes a new version of the consent text: the next
    // launch asks again and keeps the account
    final siteVersion = await consent.currentVersion();
    if (siteVersion == unknownConsentVersion) {
      // ignore: avoid_print
      print('legal-versions.json not available: new-version check skipped');
    } else {
      await adminInsert('consents', [
        {
          'user_id': newUserId,
          'consent_type': 'pd_processing',
          'document_version': 'test-older-version',
          'granted': true,
          'source': source,
        }
      ]);
      await consent.debugRestart();
      await pumpUntil(tester, () => visible(consentPage),
          reason: 'consent screen for the new version');
      expect(find.text(l10n.consentUpdatedIntro), findsOneWidget);
      await acceptConsent(tester);
      await waitForHome(tester);
      expect(account.userId, newUserId, reason: 'the account is kept');
      rows = await consentRowsOf(newUserId);
      expect(rows.first['consent_type'], 'pd_processing', reason: '$rows');
      expect(rows.first['granted'], isTrue);
      expect(rows.first['document_version'], siteVersion);
    }

    // the session is lost (refresh token gone, signed out on the website):
    // the next launch makes a new guest without asking again, and the
    // consent is recorded for that guest too
    await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    await consent.debugRestart();
    await pumpUntil(tester, () => consent.status == ConsentStatus.given,
        reason: 'no consent screen');
    expect(visible(consentPage), isFalse);
    final guestId = account.userId!;
    expect(guestId, isNot(newUserId));
    rows = await consentRowsOf(guestId);
    expect(
        rows.where((r) =>
            r['consent_type'] == 'pd_processing' && r['granted'] == true),
        hasLength(1),
        reason: 'consent of the new guest: $rows');
    await waitForHome(tester);
    // the guest that has the session now
    await deleteUser(guestId);
  });
}
