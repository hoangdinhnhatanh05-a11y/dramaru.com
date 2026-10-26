// Run through backend's `npm run test:android`; it supplies and removes a
// disposable local account. No service-role key is embedded in the test app.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/notifications_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_plan.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_player.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/widgets/checkin.dart';
import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const email = String.fromEnvironment('PARITY_EMAIL');
  const password = String.fromEnvironment('PARITY_PASSWORD');
  const marker = String.fromEnvironment('PARITY_MARKER');
  const title = String.fromEnvironment('PARITY_DRAMA_TITLE');
  const dramaId = String.fromEnvironment('PARITY_DRAMA_ID');
  const initialCoins = int.fromEnvironment('PARITY_INITIAL_COINS');
  const reward = int.fromEnvironment('PARITY_REWARD');

  testWidgets('Android has the same viewing, rewards, reports and reminders',
      (tester) async {
    expect(Platform.isAndroid, isTrue);
    expect(supabaseUrl, startsWith('http://10.0.2.2:'));
    expect(email, startsWith('android-parity-'));
    expect(password, isNotEmpty);
    expect(readerMode, isFalse);
    expect([dailyRewardsEnabled, coinWalletEnabled, purchasesEnabled],
        everyElement(isTrue));

    await app.main();
    await tester.pump();
    await consent.start();
    await account.signInWithPassword(email, password);
    await consent.debugRestart();
    await waitForHome(tester);
    if (!(await library.checkinStatus()).claimedToday) {
      // The home posters may render before the asynchronous reward popup.
      await tester.pump(const Duration(seconds: 1));
      if (find.byType(Dialog).evaluate().isEmpty) {
        await tapTab(tester, l10n.tabProfile);
      }
      final claim = find.byKey(const Key('checkin-claim')).hitTestable();
      await pumpUntil(
          tester,
          () =>
              visible(claim) &&
              tester.widget<FilledButton>(claim.first).onPressed != null,
          reason: 'daily reward ready');
      await tester.tap(claim.first);
      await pumpUntil(tester, () => account.coins == initialCoins + reward,
          reason: 'daily reward credited');
      await tester.pump(const Duration(milliseconds: 400));
      await tapTab(tester, l10n.tabHome);
    }
    expect(account.coins, initialCoins + reward);
    expect((await library.checkinStatus()).claimedToday, isTrue);

    final tabs = find.byKey(const Key('home-tabs'));
    expect(tester.widget<TabBar>(tabs).tabs.length, 3);
    final genres =
        await Request.rpc('get_drama_genres', {'p_limit': 12}) as List;
    for (final genre in genres) {
      expect(find.descendant(of: tabs, matching: find.text(genre as String)),
          findsNothing);
    }
    if (genres.isNotEmpty) {
      final genre = genres.first as String;
      await tester.tap(find.byKey(const Key('home-filter')));
      await pumpUntil(tester, () => visible(find.byKey(Key('genre-$genre'))),
          reason: 'genre filter opened');
      await tester.tap(find.byKey(Key('genre-$genre')));
      await pumpUntil(
          tester, () => !visible(find.byKey(const Key('genre-sheet'))),
          reason: 'genre selected');
      await tester
          .tap(find.descendant(of: tabs, matching: find.text(l10n.homeTabTop)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('home-filter')));
      await pumpUntil(tester, () => visible(find.byKey(Key('genre-$genre'))),
          reason: 'filter preserved when sort changed');
      expect(
          tester.widget<ChoiceChip>(find.byKey(Key('genre-$genre'))).selected,
          isTrue);
      await tester.tap(find.byKey(const Key('genre-all')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<TabBar>(tabs).controller!.index, 2);
    }

    await openDramaBySearch(tester, title);
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'Android video decoding and playback');
    expect(find.byIcon(Icons.comment), findsNothing);
    expect(find.byIcon(Icons.chat_bubble_outline), findsNothing);
    final report = find.byKey(const Key('report-episode-button')).hitTestable();
    await tester.tap(report.first);
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('episode-report-form'))),
        reason: 'private report form');
    expect(anyVideoPlaying(), isFalse);
    await tester.enterText(
        find.byKey(const Key('episode-report-details')), marker);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 600));
    await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('episode-report-send'))),
        alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('episode-report-send')));
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('episode-report-success'))),
        reason: 'report accepted by backend');
    await tapText(tester, l10n.close);
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, () => !visible(find.byType(DramaPlayerView)),
        reason: 'player closed');
    await closeSearch(tester);

    await tapTab(tester, l10n.tabProfile);
    await tapText(tester, l10n.notificationsTitle);
    await pumpUntil(tester, () => visible(find.byType(NotificationsPage)),
        reason: 'notification settings');
    Future<void> toggle(String key) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 300));
      await tester
          .tap(find.descendant(of: finder, matching: find.byType(Switch)));
    }

    // Grant after the test package is installed (Flutter removes it between
    // runs). This does not modify notification settings outside this emulator.
    debugPrint('ANDROID_PARITY_PERMISSION_READY');
    final permissionDeadline = DateTime.now().add(const Duration(seconds: 20));
    while (
        !reminders.permitted && DateTime.now().isBefore(permissionDeadline)) {
      await reminders.refresh();
      await tester.pump(const Duration(milliseconds: 250));
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(reminders.permitted, isTrue);
    await toggle('reward-reminder-switch');
    await pumpUntil(tester, () => reminders.preferences.rewards,
        reason: 'reward reminder enabled');
    await toggle('continue-reminder-switch');
    await pumpUntil(tester, () => reminders.preferences.continueWatching,
        reason: 'viewing reminder enabled');
    // Preferences change before the serial native scheduling queue finishes.
    await reminders.refresh();
    await tester.pump();
    expect(reminders.failed, isFalse);
    final native = FlutterLocalNotificationsPlugin();
    var pending = await native.pendingNotificationRequests();
    expect(
        pending
            .where((r) =>
                r.id >= rewardReminderBase &&
                r.id < rewardReminderBase + rewardHorizonDays)
            .length,
        rewardHorizonDays);
    await toggle('reward-reminder-switch');
    await pumpUntil(tester, () => !reminders.preferences.rewards,
        reason: 'reward reminder disabled');
    await reminders.refresh();
    pending = await native.pendingNotificationRequests();
    expect(
        pending.any((r) =>
            r.id >= rewardReminderBase &&
            r.id < rewardReminderBase + rewardHorizonDays),
        isFalse);
    expect(reminders.preferences.continueWatching, isTrue);

    await reminders.preview();
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    var delivered = false;
    while (DateTime.now().isBefore(deadline)) {
      final active = await native.getActiveNotifications();
      if (active.any((n) => n.id == previewReminderId)) {
        delivered = true;
        break;
      }
      await tester.pump(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    expect(delivered, isTrue,
        reason: 'Android alarm receiver posted the native notification');
    await native.cancel(id: previewReminderId);

    // Route the same payload delivered by the native plugin callback.
    reminders.receiveTap(
        ReminderTarget(ReminderKind.reward, account.userId!).encode());
    await pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isNotEmpty &&
            visible(find.byType(CheckinCard)),
        reason: 'reward notification destination');
    Navigator.of(tester.element(find.byType(Dialog).first)).pop();
    await tester.pump(const Duration(milliseconds: 400));
    reminders.receiveTap(ReminderTarget(
            ReminderKind.continueWatching, account.userId!,
            dramaId: dramaId)
        .encode());
    await pumpUntil(tester, anyVideoPlaying,
        reason: 'resume notification destination');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, () => !visible(find.byType(DramaPlayerView)),
        reason: 'final player close');
    await reminders.bindUser(null); // no alarms left for the disposable account
  }, timeout: const Timeout(Duration(minutes: 5)));
}
