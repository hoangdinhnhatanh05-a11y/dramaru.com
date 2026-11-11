// Walks through the main screens and prints "SHOT:<name>" while pausing, so a
// script can take simulator screenshots (store listing, docs). Not a check.
// Starts like a fresh install (consent screen first), then signs in with an
// email account made through the local service-role key (Mailpit code), as
// favorites, «Мой список», the wallet and the store need a saved account.
//   App Store (iOS reader app, VIP only):
//     flutter test integration_test/screenshots_walkthrough.dart -d <simulator> \
//       --dart-define-from-file=env/local.json --dart-define=IOS_READER_MODE=true \
//       --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//         | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
//     -> 00-consent 01-home 02-feed 03-player 04-vip-notice 05-my-list
//        06-profile 07-search
//   Android screens (coins, check-in, store): the same without IOS_READER_MODE
//     -> android-00-consent android-01-home ... android-10-search
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

import 'helpers.dart';

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pump(const Duration(seconds: 2));
  // ignore: avoid_print
  print('SHOT:$name');
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

// Lets the app keep running (video playing, timers) for [seconds].
Future<void> idle(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

// Search, from the home tab, for a drama by part of its title; opens the
// search page and leaves the results on screen.
Future<void> search(WidgetTester tester, String query) async {
  await tapTab(tester, l10n.tabHome);
  await openSearch(tester);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.enterText(find.byType(TextField).first, query);
  await pumpUntil(tester, () => visible(find.byType(DramaCoverTile)),
      reason: 'search results');
  await tester.testTextInput.receiveAction(TextInputAction.done);
}

Future<void> openFirstResult(WidgetTester tester) async {
  await tester.tap(find.byType(DramaCoverTile).first);
  await pumpUntil(tester, anyVideoPlaying, reason: 'player');
}

// Swipes from episode 1 to episode 4, the first locked one.
// One page at a time, checking the episode number after each swipe: a fast
// fling can skip a page on a tall screen (iPhone Pro Max).
Future<void> swipeToEpisode4(WidgetTester tester) async {
  for (var episode = 2; episode <= 4; episode++) {
    await tester.drag(find.byType(PageView).first, const Offset(0, -400));
    await pumpUntil(
        tester, () => visible(find.text(l10n.episodeNumber(episode))),
        reason: 'episode $episode');
    await tester.pump(const Duration(milliseconds: 500));
  }
}

// «Войти» in the profile with a new email account; returns its id.
Future<String> signInFromProfile(WidgetTester tester) async {
  final email = 'shots${DateTime.now().millisecondsSinceEpoch}@example.com';
  final userId = await createEmailAccount(email);
  addTearDown(() => deleteUser(userId));
  await openProfileAsGuest(tester);
  await tester.tap(find.byKey(const Key('guest-sign-in')));
  await signInWithEmailCode(tester, email);
  await pumpUntil(tester, () => account.userId == userId,
      reason: 'signed in for the screenshots');
  return userId;
}

// First launch: the consent screen, then home.
Future<void> consentScreen(WidgetTester tester, String name) async {
  await pumpUntil(tester, () => visible(consentPage), reason: 'consent screen');
  await shot(tester, name);
  await waitForHome(tester);
}

// The App Store screens: no coins or store; a locked episode shows the VIP
// notice. The account has no VIP yet.
Future<void> readerWalkthrough(WidgetTester tester) async {
  await consentScreen(tester, '00-consent');
  await signInFromProfile(tester);
  await tapTab(tester, l10n.tabHome);
  await tester.pump(const Duration(seconds: 3));
  await shot(tester, '01-home');

  await tapTab(tester, l10n.tabFeed);
  await pumpUntil(tester, anyVideoPlaying, reason: 'feed');
  await shot(tester, '02-feed');

  // open the drama from search: on its own route, nothing hidden behind it
  await search(tester, 'лекарь');
  await shot(tester, '07-search');
  await openFirstResult(tester);
  await idle(tester, 2);
  await shot(tester, '03-player');
  // into "Мой список", so that tab is not empty; long enough on episode 1
  // for the watch progress to be saved (every 10 s)
  if (visible(find.text(l10n.favoriteAdd))) {
    await tester.tap(find.byKey(const Key('favorite-button')));
    await pumpUntil(tester, () => visible(find.text(l10n.favoriteAdded)),
        reason: 'added to my list');
  }
  await idle(tester, 8);

  await swipeToEpisode4(tester);
  await pumpUntil(tester, () => visible(find.text(l10n.vipOnlyEpisode)),
      reason: 'VIP notice');
  await idle(tester, 1);
  await shot(tester, '04-vip-notice');
  await tester.tap(find.byKey(const Key('player-back')));
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.byType(BackButton).first);
  await tester.pump(const Duration(seconds: 1));

  await tapTab(tester, l10n.tabMyList);
  await pumpUntil(tester, () => visible(find.text(l10n.myListSaved)),
      reason: 'my list');
  await tester.pump(const Duration(seconds: 2));
  await shot(tester, '05-my-list');

  await tapTab(tester, l10n.tabProfile);
  await pumpUntil(tester, () => visible(find.byKey(const Key('profile-vip'))),
      reason: 'profile');
  await shot(tester, '06-profile');
}

// The Android screens: check-in, coin unlock, store.
Future<void> androidWalkthrough(WidgetTester tester) async {
  final claim = find.byKey(const Key('checkin-claim'));
  await pumpUntil(tester, () => visible(consentPage), reason: 'consent screen');
  await shot(tester, 'android-00-consent');
  await acceptConsent(tester);
  await waitForHome(tester);
  // the daily check-in pops up for a saved account
  await signInFromProfile(tester);
  await tapTab(tester, l10n.tabHome);
  await pumpUntil(
      tester,
      () =>
          visible(homePosters) ||
          visible(find.text(l10n.checkinTitle)),
      reason: 'start');
  if (visible(find.text(l10n.checkinTitle))) {
    await pumpUntil(
        tester,
        () =>
            visible(claim) &&
            tester.widget<FilledButton>(claim.first).onPressed != null,
        reason: 'check-in loaded');
    await shot(tester, 'android-02-checkin');
  }
  await waitForHome(tester);
  await tester.pump(const Duration(seconds: 3));
  await shot(tester, 'android-01-home');

  await tapTab(tester, l10n.tabFeed);
  await pumpUntil(tester, anyVideoPlaying, reason: 'feed');
  await shot(tester, 'android-03-feed');

  await search(tester, 'лекарь');
  await shot(tester, 'android-10-search');
  await openFirstResult(tester);
  await shot(tester, 'android-04-player');
  await swipeToEpisode4(tester);
  // the price and balance on the locked episode itself; nothing is spent
  final unlock = find.byKey(const Key('coin-unlock-open'));
  await pumpUntil(
      tester,
      () =>
          visible(unlock) &&
          tester.widget<FilledButton>(unlock).onPressed != null,
      reason: 'unlock notice with the price');
  await shot(tester, 'android-05-unlock');
  await tester.tap(find.byKey(const Key('player-back')));
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.byType(BackButton).first);
  await tester.pump(const Duration(seconds: 1));

  await tapTab(tester, l10n.tabMyList);
  await tester.pump(const Duration(seconds: 2));
  await shot(tester, 'android-07-my-list');

  await tapTab(tester, l10n.tabProfile);
  await tester.pump(const Duration(seconds: 2));
  await shot(tester, 'android-08-profile');

  await tester.tap(find.byKey(const Key('profile-coins')));
  await pumpUntil(tester, () => visible(find.text(l10n.storeVipSection)),
      reason: 'store');
  await shot(tester, 'android-09-store');
  await tester.tap(find.byType(BackButton).first);
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('screenshots', (tester) async {
    // IOS_READER_MODE=true on iOS gives the App Store screens; otherwise the
    // Android ones (the iOS reader app has no check-in or store)
    final reader = iosReaderMode && Platform.isIOS;
    debugReaderModeOverride = reader ? null : false;
    // store screenshots: no DEBUG ribbon (flutter test runs a debug build)
    WidgetsApp.debugAllowBannerOverride = false;
    await clearAppData();
    app.main();
    if (reader) {
      expect(readerMode, isTrue);
      await readerWalkthrough(tester);
    } else {
      await androidWalkthrough(tester);
    }
  });
}
