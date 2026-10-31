// Run with backend's test:reader-return; fixtures are owned by that harness.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/widgets/vip_only_notice.dart';
import 'helpers.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const email = String.fromEnvironment('READER_TEST_EMAIL');
  const password = String.fromEnvironment('READER_TEST_PASSWORD');
  const title = String.fromEnvironment('READER_TEST_TITLE');

  testWidgets('reader unlocks the current episode when VIP arrives while away',
      (tester) async {
    expect(email, startsWith('reader-return-'));
    expect(readerMode, isTrue);
    expect(purchasesEnabled, isFalse);
    await app.main();
    await tester.pump();
    await consent.start();
    await account.signInWithPassword(email, password);
    await consent.debugRestart();
    await waitForHome(tester);
    await tapTab(tester, l10n.tabProfile);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('reader-account-link')), findsNothing,
        reason: 'A Dart URL alone cannot enable an unentitled account link');
    final coins = account.coins;
    await openDramaBySearch(tester, title);
    await pumpUntil(tester, () => visible(find.byType(VipOnlyNotice)),
        reason: 'locked episode');
    expect(anyVideoPlaying(), isFalse);
    expect(find.byKey(const Key('vip-notice-refresh')), findsOneWidget);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    debugPrint('READER_RETURN_GRANT_READY');
    // Wait for only the harness-owned account to receive its synthetic VIP.
    // Reading the RPC directly leaves the app's cached account state untouched.
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    bool granted = false;
    while (DateTime.now().isBefore(deadline)) {
      final wallet = await Request.rpc('get_my_wallet');
      if (wallet['is_vip'] == true) {
        granted = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    expect(granted, isTrue);
    expect(account.isVip, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'VIP refresh unlocks and starts the same episode');
    expect(account.isVip, isTrue);
    expect(account.coins, coins, reason: 'No coin purchase or unlock RPC');
    expect(find.byType(VipOnlyNotice), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('player-back')));
    await tester.pump(const Duration(milliseconds: 400));
    await reminders.bindUser(null);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
