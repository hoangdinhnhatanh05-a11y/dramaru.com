import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/notifications_page.dart';
import 'package:phim_ngan_ai/src/service/notification_driver.dart';
import 'package:phim_ngan_ai/src/service/reminder_plan.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';

class FakeNotifications implements NotificationDriver {
  bool allowed = true;
  bool grant = true;
  int prompts = 0;
  String? launchPayload;
  Completer<void>? scheduleGate;
  final pending = <int, PlannedReminder>{};
  @override
  Future<String?> initialize(void Function(String?) onTap) async =>
      launchPayload;
  @override
  Future<tz.Location> location() async => tz.getLocation('Asia/Ho_Chi_Minh');
  @override
  Future<bool> permitted() async => allowed;
  @override
  Future<bool> requestPermission() async {
    prompts++;
    return allowed = grant;
  }

  @override
  Future<bool> openSettings() async => true;
  @override
  Future<void> cancel(int id) async {
    pending.remove(id);
  }

  @override
  Future<void> schedule(PlannedReminder reminder) async {
    await scheduleGate?.future;
    pending[reminder.id] = reminder;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  final now = DateTime.utc(2026, 10, 26, 8);
  late FakeNotifications driver;
  late ReminderService service;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugFeatureOptionsOverride = const AppFeatureOptions();
    driver = FakeNotifications();
    service = ReminderService(driver: driver, clock: () => now);
    await service.initialize();
    await service.bindUser('alice');
  });
  tearDown(() {
    debugFeatureOptionsOverride = null;
    service.dispose();
  });

  test('first launch neither asks permission nor opts into reminders',
      () async {
    await service.updateReward('alice', now);
    await service.refresh();
    expect(driver.prompts, 0);
    expect(driver.pending, isEmpty);
    expect(service.preferences.rewards, isFalse);
  });

  test('permission denial does not save an enabled preference', () async {
    driver.allowed = false;
    driver.grant = false;
    await service.setPreferences(const ReminderPreferences(rewards: true));
    expect(driver.prompts, 1);
    expect(service.preferences.rewards, isFalse);
    expect(driver.pending, isEmpty);
  });

  test('claim cancels tonight; status reschedules only after server reset',
      () async {
    await service.updateReward('alice', now);
    await service.setPreferences(const ReminderPreferences(rewards: true));
    expect(driver.pending.length, 14);
    expect(driver.pending.values.first.when.day, 26);
    await service.rewardClaimed('alice');
    final reset = DateTime.utc(2026, 10, 26, 21); // midnight Moscow
    await service.updateReward('alice', reset);
    expect(driver.pending.values.every((r) => !r.when.isBefore(reset)), isTrue);
    expect(driver.pending.values.first.when.day, 27);
  });

  test('turning a type off works without prompting after OS permission revoked',
      () async {
    await service.setPreferences(
        const ReminderPreferences(rewards: true, continueWatching: true));
    driver.allowed = false;
    await service.refresh();
    await service.setPreferences(service.preferences.copyWith(rewards: false));
    expect(driver.prompts, 0);
    expect(service.preferences.rewards, isFalse);
    expect(service.preferences.continueWatching, isTrue);
    expect(driver.pending, isEmpty);
  });

  test('progress updates replace one reminder; completion cancels it',
      () async {
    await service
        .setPreferences(const ReminderPreferences(continueWatching: true));
    for (var second = 10; second <= 40; second += 10) {
      await service.recordWatch(
          'alice',
          WatchReminder(
              dramaId: 'movie', episode: 2, seconds: second, watchedAt: now));
    }
    expect(driver.pending.length, 1);
    expect(driver.pending[continueReminderId]!.target.dramaId, 'movie');
    await service.recordWatch('alice', null);
    expect(driver.pending, isEmpty);
  });

  test('account switch clears pending requests, preferences and history',
      () async {
    await service.updateReward('alice', now);
    await service.setPreferences(const ReminderPreferences(rewards: true));
    service.receiveTap(
        const ReminderTarget(ReminderKind.reward, 'alice').encode());
    await service.bindUser('bob');
    await service.updateReward('alice', now); // late request for old account
    expect(service.pendingTap.value, isNull);
    expect(service.preferences.rewards, isFalse);
    expect(driver.pending, isEmpty);
    expect(service.watch, isNull);
  });

  test('account switch during native scheduling cannot leave old reminders',
      () async {
    await service.updateReward('alice', now);
    driver.scheduleGate = Completer<void>();
    final enabling =
        service.setPreferences(const ReminderPreferences(rewards: true));
    await Future<void>.delayed(Duration.zero);
    final switching = service.bindUser('bob');
    driver.scheduleGate!.complete();
    await enabling;
    await switching;
    expect(driver.pending, isEmpty);
    expect(service.userId, 'bob');
  });

  test(
      'preferences persist for same account; disabled feature removes reward requests',
      () async {
    await service.updateReward('alice', now);
    await service.setPreferences(
        const ReminderPreferences(rewards: true, hour: 19, minute: 30));
    final restored = ReminderService(driver: driver, clock: () => now);
    await restored.initialize();
    await restored.bindUser('alice');
    expect(restored.preferences.hour, 19);
    expect(restored.preferences.rewards, isTrue);
    debugFeatureOptionsOverride = const AppFeatureOptions(dailyRewards: false);
    await restored.refresh();
    expect(driver.pending, isEmpty);
    await restored.bindUser(null);
    expect(
        (await SharedPreferences.getInstance())
            .getString(ReminderService.storageKey),
        isNull);
    restored.dispose();
  });

  test('cold-launch payload is retained; malformed routing data is ignored',
      () async {
    final payload = const ReminderTarget(ReminderKind.continueWatching, 'alice',
            dramaId: 'movie')
        .encode();
    driver.launchPayload = payload;
    final cold = ReminderService(driver: driver);
    await cold.initialize();
    expect(cold.pendingTap.value?.dramaId, 'movie');
    expect(ReminderTarget.decode('not json'), isNull);
    expect(
        ReminderTarget.decode(
            '{"v":1,"kind":"continueWatching","user":"alice"}'),
        isNull);
    cold.dispose();
  });

  test('DST keeps daily reminders at the selected local wall-clock time', () {
    final plan = planReminders(
        now: DateTime.utc(2026, 10, 24, 12),
        location: tz.getLocation('Europe/Berlin'),
        userId: 'alice',
        preferences: const ReminderPreferences(rewards: true),
        rewardsAvailable: true,
        nextRewardAt: DateTime.utc(2026, 10, 24));
    expect(plan.length, 14);
    expect(plan.every((r) => r.when.hour == 20 && r.when.minute == 0), isTrue);
    expect(plan[1].when.difference(plan[0].when).inHours, 25);
  });

  test('viewing reminder avoids night and is never repeated from stale history',
      () {
    final location = tz.getLocation('Europe/Moscow');
    final watched = DateTime.utc(2026, 10, 26, 20); // 23:00 Moscow
    List<PlannedReminder> plan(DateTime time) => planReminders(
        now: time,
        location: location,
        userId: 'alice',
        preferences: const ReminderPreferences(continueWatching: true),
        rewardsAvailable: false,
        watch: WatchReminder(
            dramaId: 'movie', episode: 1, seconds: 20, watchedAt: watched));
    final reminder = plan(watched).single;
    expect(reminder.when.hour, 10);
    expect(reminder.when.day, 28);
    expect(plan(watched.add(const Duration(days: 3))), isEmpty);
  });

  test('reward and viewing reminders remain at least two hours apart', () {
    final watched = DateTime.utc(2026, 10, 26, 15); // 18:00 Moscow
    final plan = planReminders(
        now: watched,
        location: tz.getLocation('Europe/Moscow'),
        userId: 'alice',
        preferences: const ReminderPreferences(
            rewards: true, continueWatching: true, hour: 19, minute: 30),
        rewardsAvailable: true,
        nextRewardAt: watched,
        watch: WatchReminder(
            dramaId: 'movie', episode: 1, seconds: 20, watchedAt: watched));
    final viewing = plan.firstWhere((r) => r.id == continueReminderId);
    expect(viewing.when.hour, 10); // moved past the night interval
    for (final reward in plan.where((r) => r.id != continueReminderId)) {
      expect(reward.when.difference(viewing.when).abs(),
          greaterThanOrEqualTo(const Duration(hours: 2)));
    }
  });

  testWidgets('settings expose independent controls and hide disabled rewards',
      (tester) async {
    final text = lookupAppLocalizations(appLocale);
    final uiService = ReminderService(driver: driver, clock: () => now);
    await uiService.initialize();
    await uiService.bindUser('alice');
    debugFeatureOptionsOverride = const AppFeatureOptions(dailyRewards: false);
    await tester.pumpWidget(MaterialApp(
        locale: appLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NotificationsPage(service: uiService)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reward-reminder-switch')), findsNothing);
    expect(find.text(text.notificationsContinue), findsOneWidget);
    expect(uiService.ready, isTrue);
    expect(uiService.userId, 'alice');
    expect(
        tester
            .widget<SwitchListTile>(
                find.byKey(const Key('continue-reminder-switch')))
            .onChanged,
        isNotNull);
    await tester.tap(find.descendant(
        of: find.byKey(const Key('continue-reminder-switch')),
        matching: find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(uiService.preferences.continueWatching, isTrue);
    expect(uiService.preferences.rewards, isFalse);
    await tester.pumpWidget(const SizedBox());
    uiService.dispose();
  });
}
