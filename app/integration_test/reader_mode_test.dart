// iOS reader mode on the simulator: no coins or commerce anywhere, a locked
// episode shows a neutral VIP notice instead of the unlock dialog, and the
// same episode plays once the account has VIP (bought on the website, given
// here through the local service-role key):
//   flutter test integration_test/reader_mode_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json --dart-define=IOS_READER_MODE=true \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
// Without the IOS_READER_MODE define the test forces reader mode itself.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/store_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/common/coin_badge.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/series_modal.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/series_pay_modal.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/single_unlock_modal.dart';
import 'package:phim_ngan_ai/src/widgets/checkin.dart';

import 'helpers.dart';

// «Эта серия доступна с ВИП‑доступом»: Russian letters (168-FZ), with a
// non-breaking hyphen
final _vipNotice = l10n.vipOnlyEpisode;

void expectNoCommerceWidgets(String where) {
  expectNoCommerce(where);
  expectRussianOnly(where);
  for (final type in [
    CoinBadge,
    CheckinCard,
    StorePage,
    SingleUnLockModal,
    SeriesPayModal
  ]) {
    expect(find.byType(type, skipOffstage: false), findsNothing,
        reason: '$type on $where');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reader mode: no commerce, VIP notice, VIP plays',
      (tester) async {
    if (iosReaderMode && Platform.isIOS) {
      // the real build switch: IOS_READER_MODE=true on iOS
      debugReaderModeOverride = null;
      debugPrint('reader mode from IOS_READER_MODE=true');
    } else {
      debugReaderModeOverride = true;
      debugPrint('reader mode forced by the test');
    }
    // Strict reader configuration hides free features explicitly.
    debugFeatureOptionsOverride =
        const AppFeatureOptions(dailyRewards: false, coinWallet: false);
    addTearDown(() {
      debugFeatureOptionsOverride = null;
      debugReaderModeOverride = null;
    });
    expect(readerMode, isTrue);
    expect(_vipNotice, 'Эта серия доступна с ВИП\u2011доступом');

    // a viewer who signed up on the website with this email (no VIP yet)
    final email = 'reader${DateTime.now().millisecondsSinceEpoch}@example.com';
    final userId = await createEmailAccount(email);

    // first launch, as for an App Store reviewer: the consent screen has
    // no commerce either (checked by waitForHome)
    await clearAppData();
    app.main();
    await pumpUntil(tester, () => visible(consentPage),
        reason: 'consent screen on first launch');
    await waitForHome(tester);
    // a check-in popup would have shown by now
    await tester.pump(const Duration(seconds: 3));
    expectNoCommerceWidgets('home');

    // "Рекомендации" feed
    await tapTab(tester, l10n.tabFeed);
    await pumpUntil(tester, anyVideoPlaying, reason: 'feed video playing');
    expectNoCommerceWidgets('feed');

    // profile: no wallet, check-in, coin history or store; VIP status only
    await openProfileAsGuest(tester);
    await pumpUntil(tester, () => visible(find.text(l10n.vipInactive)),
        reason: 'VIP status card');
    expect(find.text(l10n.profileGuest), findsOneWidget);
    expect(find.text(l10n.signIn), findsOneWidget);
    if (iosAccountLinkUrl.isEmpty) {
      expect(find.text(l10n.menuAccountManage), findsNothing);
    }
    expectNoCommerceWidgets('profile');
    // the account texts do not talk about coins either
    await tapText(tester, l10n.profileSave);
    await pumpUntil(
        tester, () => visible(find.text(l10n.accountSheetTitleSave)),
        reason: 'save account sheet');
    expect(find.text(l10n.accountSheetSubtitleSaveReader), findsOneWidget);
    expectNoCommerceWidgets('save account sheet');
    await tester.tapAt(const Offset(200, 120));
    await pumpUntil(
        tester, () => !visible(find.text(l10n.accountSheetTitleSave)),
        reason: 'sheet closed');
    await tapText(tester, l10n.menuDeleteAccount);
    await pumpUntil(tester, () => visible(find.text(l10n.deleteForever)),
        reason: 'delete dialog');
    expect(
        find.text(l10n.deleteAccountGuestWarning(l10n.deleteAccountDataReader)),
        findsOneWidget);
    expectNoCommerceWidgets('delete account dialog');
    await tapText(tester, l10n.cancel);
    await tester.pump(const Duration(milliseconds: 500));

    // "Мой список"
    await tapTab(tester, l10n.tabMyList);
    await pumpUntil(tester, () => visible(find.text(l10n.myListSaved)),
        reason: 'my list');
    expectNoCommerceWidgets('my list');

    // player: episodes 1-3 are free
    await openDramaBySearch(tester, 'Перерождение и месть');
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(1))),
        reason: 'drama player');
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode 1 playing');
    expectNoCommerceWidgets('player');
    // no "unlock all" in the episode list
    await tester.tap(find.byKey(const Key('episode-list-button')));
    await tester.pump(const Duration(milliseconds: 300));
    await pumpUntil(tester, () => visible(find.byType(SeriesModal)),
        reason: 'episode list');
    expect(find.byKey(const Key('unlock-all-series')), findsNothing);
    expect(find.text(l10n.unlockAllSeries), findsNothing);
    expectNoCommerceWidgets('episode list');
    await tester.tapAt(const Offset(200, 80));
    await tester.pump(const Duration(seconds: 1));

    // episode 4 is locked: a neutral notice, no unlock dialog, no coins spent
    final coinsBefore = account.coins;
    for (var i = 0; i < 3; i++) {
      await tester.fling(
          find.byType(PageView).first, const Offset(0, -500), 2500);
      await tester.pump(const Duration(milliseconds: 800));
    }
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(4))),
        reason: 'episode 4 page');
    await pumpUntil(tester, () => visible(find.text(_vipNotice)),
        reason: 'VIP notice on the locked episode');
    await tester.pump(const Duration(seconds: 2));
    expect(anyVideoPlaying(), isFalse);
    expect(find.text(l10n.vipOnlySignInHint), findsOneWidget);
    expect(find.byKey(const Key('unlock-single')), findsNothing);
    expectNoCommerceWidgets('locked episode');

    // the guest signs in from the notice with the website account (no VIP
    // yet): the episode stays locked
    await tester.tap(find.byKey(const Key('vip-notice-sign-in')));
    await pumpUntil(
        tester, () => visible(find.text(l10n.accountSheetTitleLogin)),
        reason: 'login sheet');
    expectNoCommerceWidgets('login sheet');
    // «электронная почта» and the 16+ statement
    expect(find.text(l10n.accountSheetSubtitleLogin), findsOneWidget);
    expect(find.text(l10n.ageConfirm16), findsOneWidget);
    await signInWithEmailCode(tester, email);
    await pumpUntil(tester, () => account.userId == userId,
        reason: 'signed in to the website account');
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(_vipNotice), findsOneWidget);
    expect(find.byKey(const Key('vip-notice-sign-in')), findsNothing);
    expect(anyVideoPlaying(), isFalse);

    // VIP bought on the website: tapping the locked episode checks the
    // account again and the same episode plays
    await grantVip(userId);
    await tester.tap(find.text(_vipNotice));
    await pumpUntil(tester, () => account.isVip, reason: 'VIP seen by the app');
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode 4 playing');
    expect(find.text(l10n.episodeNumber(4)), findsOneWidget);
    expect(find.text(_vipNotice), findsNothing);
    expect(account.coins, coinsBefore, reason: 'no coins spent');
    expectNoCommerceWidgets('VIP episode');
    await tester.tap(find.byKey(const Key('player-back')));
    await tester.pump(const Duration(seconds: 1));
    await closeSearch(tester);

    // profile: email, VIP status and expiry ("до 23.11.2026")
    await tapTab(tester, l10n.tabProfile);
    await pumpUntil(tester, () => visible(find.text(l10n.vipActive)),
        reason: 'VIP active in the profile');
    expect(l10n.vipActive, 'ВИП\u2011доступ активен');
    expect(find.text(email), findsOneWidget);
    expect(find.text(l10n.vipUntil(account.vipUntil!)), findsOneWidget);
    expect(
        find.textContaining(RegExp(r'^до \d\d\.\d\d\.\d{4}$')), findsOneWidget);
    expectNoCommerceWidgets('profile with VIP');

    // sign out and remove the test account
    await signOut(tester);
    await pumpUntil(tester, () => account.isAnonymous && !account.isVip,
        reason: 'signed out');
    await deleteUser(userId);
  });
}
