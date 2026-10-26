// Consent to the processing of personal data (152-FZ) on a fresh install:
// the consent screen comes before any account (a guest account is personal
// data too), the consents reach the server log (record_consent), the
// newsletter switch in the profile records a withdrawal at once, and
// withdrawing the consent to personal data processing deletes the account
// and shows the consent screen again; a new version of the consent text asks
// again (same account), a lost session gets a new guest with its consent
// recorded:
//   flutter test integration_test/consent_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';

import 'helpers.dart';

final _version = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('consent before the guest account, newsletters, withdrawal',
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

    // profile: the newsletter switch is on; turning it off records a
    // withdrawal right away
    await tapTab(tester, l10n.tabProfile);
    final marketingSwitch = find.byKey(const Key('marketing-switch'));
    SwitchListTile tile() => tester.widget<SwitchListTile>(marketingSwitch);
    await pumpUntil(
        tester, () => visible(marketingSwitch) && tile().onChanged != null,
        reason: 'newsletter switch loaded');
    expect(tile().value, isTrue);
    expect(find.text(l10n.menuMarketing), findsOneWidget);
    expectRussianOnly('profile');
    await tester.ensureVisible(marketingSwitch);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(marketingSwitch);
    await pumpUntil(tester, () => !tile().value && tile().onChanged != null,
        reason: 'newsletter switch off and saved');
    rows = await consentRowsOf(userId);
    final marketing =
        rows.firstWhere((r) => r['consent_type'] == 'marketing');
    expect(marketing['granted'], isFalse,
        reason: 'latest marketing record is a withdrawal: $rows');
    expect(marketing['source'], source);

    // withdrawing the consent to personal data processing: explained,
    // confirmed, recorded, then the account is deleted and the consent
    // screen is back
    final withdrawnAfter = DateTime.now().toUtc().subtract(
        const Duration(seconds: 5));
    await tapText(tester, l10n.menuWithdrawConsent);
    await pumpUntil(
        tester, () => visible(find.text(l10n.withdrawConsentTitle)),
        reason: 'withdraw dialog');
    expect(
        find.text(l10n.withdrawConsentBody(readerMode
            ? l10n.deleteAccountDataReader
            : l10n.deleteAccountData)),
        findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.withdrawConsentAction));
    await pumpUntil(tester, () => visible(consentPage),
        reason: 'consent screen after the withdrawal');
    expect(account.userId, isNull);
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(await userExists(userId), isFalse, reason: 'account deleted');
    // the withdrawal stays in the log (user_id is cleared with the account)
    final withdrawals = await consentRows(
        'user_id=is.null&consent_type=eq.pd_processing&granted=eq.false'
        '&created_at=gte.${withdrawnAfter.toIso8601String()}');
    expect(withdrawals.where((r) => r['source'] == source), isNotEmpty,
        reason: 'withdrawal recorded');

    // agreeing again (personal data only) makes a new guest without the
    // newsletter consent
    await acceptConsent(tester);
    await waitForHome(tester);
    final newUserId = account.userId!;
    expect(newUserId, isNot(userId));
    rows = await consentRowsOf(newUserId);
    expect(
        rows.where((r) =>
            r['consent_type'] == 'pd_processing' && r['granted'] == true),
        hasLength(1));
    expect(rows.where((r) => r['consent_type'] == 'marketing'), isEmpty);
    await tapTab(tester, l10n.tabProfile);
    await pumpUntil(
        tester, () => visible(marketingSwitch) && tile().onChanged != null,
        reason: 'newsletter switch of the new guest');
    expect(tile().value, isFalse);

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
    // the guest whose session was lost
    await deleteUser(newUserId);
  });
}
