// End-to-end check on a simulator against the local backend:
//   flutter test integration_test/app_test.dart -d <simulator> --dart-define-from-file=env/local.json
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
    final coinsBefore = account.coins;
    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byType(PageView).first, const Offset(0, -500), 2500);
      await tester.pump(const Duration(milliseconds: 800));
    }
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(4))),
        reason: 'episode 4 page');

    final unlockButton = find.byKey(const Key('unlock-single'));
    await pumpUntil(
        tester,
        () => unlockButton.evaluate().isNotEmpty || anyVideoPlaying(),
        reason: 'unlock dialog or already unlocked episode');
    if (unlockButton.evaluate().isNotEmpty) {
      // "Открыть серию 4", "Открыть серию · 10 монет", "Баланс: N монет"
      expect(find.text(l10n.unlockEpisodeTitle(4)), findsOneWidget);
      expect(find.text(l10n.unlockThisEpisode(10)), findsOneWidget);
      expect(find.text(l10n.unlockBalance(coinsBefore)), findsOneWidget);
      expectRussianOnly('unlock dialog');
      await tester.tap(unlockButton);
      await pumpUntil(tester, () => account.coins == coinsBefore - 10,
          reason: 'coins charged once');
    }
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode 4 playing');
    expectRussianOnly('player');
  });
}
