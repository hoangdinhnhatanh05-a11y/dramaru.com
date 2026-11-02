// backend/tests/reader-return.mjs --spend owns this local account and drama.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const email = String.fromEnvironment('READER_TEST_EMAIL');
  const password = String.fromEnvironment('READER_TEST_PASSWORD');
  const title = String.fromEnvironment('READER_TEST_TITLE');
  const dramaId = String.fromEnvironment('READER_TEST_DRAMA');

  testWidgets('earned coins unlock a video with purchases disabled',
      (tester) async {
    expect(email, startsWith('reader-return-'));
    expect(readerMode, isFalse);
    expect(purchasesEnabled, isFalse);
    await app.main();
    await tester.pump();
    await consent.start();
    await account.signInWithPassword(email, password);
    await consent.debugRestart();
    await waitForHome(tester);
    final before = account.coins;
    final quote =
        await Request.rpc('get_unlock_quote', {'p_drama_id': dramaId});
    final price = quote['episode_price'] as int;
    expect(before, greaterThanOrEqualTo(price));
    await openDramaBySearch(tester, title);
    final confirm = find.byKey(const Key('unlock-single'));
    await pumpUntil(tester, () => visible(confirm),
        reason: 'coin price confirmation');
    expect(find.text(l10n.unlockTopUp), findsNothing);
    expect(anyVideoPlaying(), isFalse);
    // VIP stays a separate, usable option even when buying passes is paused.
    await tester.tap(find.byKey(const Key('unlock-vip')));
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('vip-access-sheet'))),
        reason: 'VIP benefits and access status');
    await tester.pumpAndSettle();
    expect(find.text(l10n.storeVipSectionHint), findsWidgets);
    expect(account.coins, before, reason: 'choosing VIP does not spend coins');
    await tester.ensureVisible(find.byKey(const Key('vip-access-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vip-access-close')));
    await pumpUntil(
        tester, () => !visible(find.byKey(const Key('vip-access-sheet'))),
        reason: 'return from VIP');
    await tester.tap(find.byKey(const Key('coin-unlock-open')));
    await pumpUntil(tester, () => visible(confirm),
        reason: 'coin confirmation after VIP');
    // Dismissing the quote must not charge, and a visible button can reopen it.
    await tester.tapAt(const Offset(12, 80));
    await tester.pumpAndSettle();
    expect(account.coins, before);
    expect(confirm, findsNothing);
    await tester.tap(find.byKey(const Key('coin-unlock-open')));
    await pumpUntil(tester, () => visible(confirm),
        reason: 'reopened price confirmation');
    await tester.tap(confirm);
    await pumpUntil(tester, () => account.coins == before - price,
        reason: 'one debit');
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'newly opened episode plays');
    final episodes =
        await Request.rpc('get_drama_list', {'p_drama_id': dramaId}) as List;
    expect(episodes.single['vip'], isFalse);
    await tester.tap(find.byKey(const Key('player-back')));
    await tester.pump(const Duration(milliseconds: 400));
    await closeSearch(tester);
    await openDramaBySearch(tester, title);
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'already opened episode plays');
    expect(account.coins, before - price,
        reason: 'reopening does not charge again');
    expect(confirm, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('player-back')));
    await tester.pump(const Duration(milliseconds: 400));
    await reminders.bindUser(null);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
