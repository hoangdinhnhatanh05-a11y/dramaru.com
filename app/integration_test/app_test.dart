// End-to-end check on a simulator against the local backend:
//   flutter test integration_test/app_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
// A guest signs in on the locked episode with an email account made through
// the service-role key (code from Mailpit).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('home, feed playback and coin unlock', (tester) async {
    // coins and unlocking exist outside reader mode only (Android)
    debugReaderModeOverride = false;
    app.main();
    await waitForHome(tester);
    expect(account.isLogin, isTrue);
    expectRussianOnly('home');

    // "Рекомендации" feed autoplays episode 1
    await tapTab(tester, l10n.tabFeed);
    await pumpUntil(tester, anyVideoPlaying, reason: 'feed video playing');
    expectRussianOnly('feed');

    // open a drama (through search)
    await openDramaBySearch(tester, 'Перерождение и месть');
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(1))),
        reason: 'drama player');
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode 1 playing');

    // episodes 2 and 3 are free, episode 4 is locked
    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byType(PageView).first, const Offset(0, -500), 2500);
      await tester.pump(const Duration(milliseconds: 800));
    }
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(4))),
        reason: 'episode 4 page');

    // the price is on the locked episode itself; a guest is asked to sign
    // in there first, and signing in keeps the player on episode 4
    final open = find.byKey(const Key('coin-unlock-open'));
    await pumpUntil(tester, () => visible(open) || anyVideoPlaying(),
        reason: 'unlock notice or already unlocked episode');
    if (visible(open)) {
      if (!account.isRegistered) {
        final email =
            'unlock${DateTime.now().millisecondsSinceEpoch}@example.com';
        final userId = await createEmailAccount(email);
        addTearDown(() => deleteUser(userId));
        await tester.tap(open);
        await signInWithEmailCode(tester, email);
        await pumpUntil(tester, () => account.userId == userId,
            reason: 'signed in from the locked episode');
      }
      // "Открыть серию 4", "Баланс: N монет", "Открыть серию · 10 монет"
      await pumpUntil(
          tester, () => visible(find.text(l10n.unlockThisEpisode(10))),
          reason: 'price for the signed-in account');
      final coinsBefore = account.coins;
      expect(find.text(l10n.episodeNumber(4)), findsOneWidget,
          reason: 'still on episode 4');
      expect(find.text(l10n.unlockEpisodeTitle(4)), findsOneWidget);
      expect(find.text(l10n.unlockBalance(coinsBefore)), findsOneWidget);
      expectRussianOnly('unlock notice');
      await tester.tap(open);
      await pumpUntil(tester, () => account.coins == coinsBefore - 10,
          reason: 'coins charged once');
    }
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode 4 playing');
    expectRussianOnly('player');
  });
}
