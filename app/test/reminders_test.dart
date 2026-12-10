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
import 'package:phim_ngan_ai/src/widgets/notification_prompt.dart';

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

  test('enableAll requests OS permission once and turns on every category',
      () async {
    driver.allowed = false;
    driver.grant = true;
    await service.updateReward('alice', now);
    await service.recordWatch(
        'alice',
        WatchReminder(
            dramaId: 'movie',
            episode: 2,
            seconds: 30,
            watchedAt: now,
            title: 'Секрет миллиардера'));
    await service.updateRecommendations('alice', const [
      RecommendationReminder(dramaId: 'reco-1', title: 'Новая любовь'),
      RecommendationReminder(dramaId: 'reco-2', title: 'Тайный брак'),
    ]);
    final ok = await service.enableAll();
    expect(ok, isTrue);
    expect(driver.prompts, 1);
    expect(service.prompted, isTrue);
    expect(service.preferences.rewards, isTrue);
    expect(service.preferences.continueWatching, isTrue);
    expect(service.preferences.recommendations, isTrue);
    expect(service.preferences.configured, isTrue);
    expect(
      driver.pending.values
          .where((r) => r.target.kind == ReminderKind.reward)
          .length,
      14,
    );
    expect(
      driver.pending.values
          .where((r) => r.target.kind == ReminderKind.continueWatching)
          .length,
      continueReminderStages.length,
    );
    expect(
      driver.pending.values
          .where((r) => r.target.kind == ReminderKind.recommendation)
          .length,
      recommendationMaxCount,
    );
    expect(driver.pending.length, lessThanOrEqualTo(40));
  });

  test('autoEnableIfPermitted enables unconfigured user but respects opt-off',
      () async {
    await service.autoEnableIfPermitted();
    expect(service.preferences.rewards, isTrue);
    expect(service.preferences.continueWatching, isTrue);
    expect(service.preferences.recommendations, isTrue);

    await service.setPreferences(const ReminderPreferences());
    await service.autoEnableIfPermitted();
    expect(service.preferences.anyEnabled, isFalse);
    expect(service.preferences.configured, isTrue);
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

  test('progress updates replace 1d/3d/7d sequence; completion cancels all',
      () async {
    await service
        .setPreferences(const ReminderPreferences(continueWatching: true));
    for (var second = 10; second <= 40; second += 10) {
      await service.recordWatch(
          'alice',
          WatchReminder(
              dramaId: 'movie',
              episode: 2,
              seconds: second,
              watchedAt: now,
              title: 'Моя история'));
    }
    expect(driver.pending.length, continueReminderStages.length);
    expect(driver.pending[continueReminderId]!.target.dramaId, 'movie');
    expect(driver.pending[continueReminderId]!.displayTitle, 'Моя история');
    expect(driver.pending[continueReminderId]!.episode, 2);
    await service.recordWatch('alice', null);
    expect(driver.pending, isEmpty);
  });

  test('18+ drama titles are stripped from storage and planned reminders',
      () async {
    final watch = WatchReminder(
      dramaId: 'adult-1',
      episode: 4,
      seconds: 25,
      watchedAt: now,
      title: 'Секретный 18+ сериал',
      isAdult: true,
    );
    expect(watch.toJson().containsKey('title'), isFalse);
    final plan = planReminders(
      now: now,
      location: tz.getLocation('Europe/Moscow'),
      userId: 'alice',
      preferences: ReminderPreferences.allEnabled(),
      rewardsAvailable: false,
      watch: watch,
      recommendations: const [
        RecommendationReminder(
            dramaId: 'adult-2', title: 'Другой 18+', isAdult: true),
        RecommendationReminder(
            dramaId: 'norm-1', title: 'Обычный хит', isAdult: false),
      ],
    );
    for (final item in plan.where((r) => r.isAdult)) {
      expect(item.displayTitle, isNull);
    }
    expect(
      plan
          .firstWhere((r) => r.target.dramaId == 'norm-1')
          .displayTitle,
      'Обычный хит',
    );
  });

  test('seedWatchIfEmpty fills from server without overwriting newer local watch',
      () async {
    await service
        .setPreferences(const ReminderPreferences(continueWatching: true));
    await service.seedWatchIfEmpty(
        'alice',
        WatchReminder(
            dramaId: 'from-web',
            episode: 5,
            seconds: 12,
            watchedAt: now.subtract(const Duration(hours: 2)),
            title: 'С сайта'));
    expect(service.watch?.dramaId, 'from-web');
    await service.recordWatch(
        'alice',
        WatchReminder(
            dramaId: 'local-new',
            episode: 1,
            seconds: 30,
            watchedAt: now,
            title: 'На телефоне'));
    await service.seedWatchIfEmpty(
        'alice',
        WatchReminder(
            dramaId: 'older-web',
            episode: 3,
            seconds: 10,
            watchedAt: now.subtract(const Duration(hours: 1))));
    expect(service.watch?.dramaId, 'local-new');
  });

  test('guest upgrade keeps preferences; registered account switch clears all',
      () async {
    await service.bindUser('guest-1', registered: false);
    await service.enableAll();
    await service.recordWatch(
        'guest-1',
        WatchReminder(
            dramaId: 'free-ep',
            episode: 1,
            seconds: 20,
            watchedAt: now,
            title: 'Первая серия'));
    // Guests never get daily reward reminders.
    await service.updateReward('guest-1', now);
    expect(
        driver.pending.values.any((r) => r.target.kind == ReminderKind.reward),
        isFalse);
    expect(
        driver.pending.values
            .any((r) => r.target.kind == ReminderKind.continueWatching),
        isTrue);

    // Guest signs in as alice -> keeps enabled switches and watch reminder.
    await service.bindUser('alice', registered: true);
    expect(service.preferences.continueWatching, isTrue);
    expect(service.preferences.recommendations, isTrue);
    expect(service.preferences.rewards, isTrue);
    expect(service.watch?.dramaId, 'free-ep');

    // Registered alice switches to bob -> wipes everything.
    service.receiveTap(
        const ReminderTarget(ReminderKind.reward, 'alice').encode());
    await service.bindUser('bob', registered: true);
    await service.updateReward('alice', now);
    expect(service.pendingTap.value, isNull);
    expect(service.preferences.rewards, isFalse);
    expect(service.preferences.recommendations, isFalse);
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

  test('cold-launch payload is retained; campaign allows optional dramaId',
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
    expect(
        ReminderTarget.decode('{"v":1,"kind":"recommendation","user":"alice"}'),
        isNull);
    final camp =
        ReminderTarget.decode('{"v":1,"kind":"campaign","user":"alice"}');
    expect(camp?.kind, ReminderKind.campaign);
    expect(camp?.dramaId, isNull);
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

  test('viewing reminders avoid night and drop expired stages', () {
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
    final initial = plan(watched);
    expect(initial.length, 4);
    expect(initial.first.when.hour, 10);
    expect(initial.first.when.day, 27);
    expect(initial[1].when.hour, 10);
    expect(initial[1].when.day, 28);
    expect(plan(watched.add(const Duration(days: 4))).length, 1);
    expect(plan(watched.add(const Duration(days: 9))), isEmpty);
  });

  test('recommendations cover 4 daily prime-time slots starting same day', () {
    final morning = DateTime.utc(2026, 10, 26, 6, 30); // 09:30 Moscow
    final plan = planReminders(
      now: morning,
      location: tz.getLocation('Europe/Moscow'),
      userId: 'alice',
      preferences: const ReminderPreferences(recommendations: true),
      rewardsAvailable: false,
      recommendations: const [
        RecommendationReminder(dramaId: 'd1', title: 'Драма 1'),
        RecommendationReminder(dramaId: 'd2', title: 'Драма 2'),
        RecommendationReminder(dramaId: 'd3', title: 'Драма 3'),
        RecommendationReminder(dramaId: 'd4', title: 'Драма 4'),
      ],
    );
    expect(plan.length, recommendationMaxCount);
    final day1 = plan.where((r) => r.when.day == 26).toList();
    expect(day1.map((r) => r.slot).toList(), [
      ReminderSlot.morning,
      ReminderSlot.lunch,
      ReminderSlot.dinner,
      ReminderSlot.bedtime,
    ]);
  });

  test('all reminder types remain at least two hours apart', () {
    final watched = DateTime.utc(2026, 10, 26, 15); // 18:00 Moscow
    final plan = planReminders(
        now: watched,
        location: tz.getLocation('Europe/Moscow'),
        userId: 'alice',
        preferences: ReminderPreferences.allEnabled(hour: 19, minute: 30),
        rewardsAvailable: true,
        nextRewardAt: watched,
        watch: WatchReminder(
            dramaId: 'movie', episode: 1, seconds: 20, watchedAt: watched),
        recommendations: const [
          RecommendationReminder(dramaId: 'reco-1', title: 'Хит дня'),
        ]);
    for (var i = 0; i < plan.length; i++) {
      for (var j = i + 1; j < plan.length; j++) {
        expect(plan[i].when.difference(plan[j].when).abs(),
            greaterThanOrEqualTo(const Duration(hours: 2)));
      }
    }
  });

  testWidgets('settings expose all switches, enable-all CTA, and hide disabled rewards',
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
    expect(find.byKey(const Key('reco-reminder-switch')), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications-enable-all')));
    await tester.pumpAndSettle();
    expect(uiService.preferences.continueWatching, isTrue);
    expect(uiService.preferences.recommendations, isTrue);
    expect(find.byKey(const Key('notifications-enable-all')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    uiService.dispose();
  });

  testWidgets('one-tap prompt dialog enables all notifications when accepted',
      (tester) async {
    driver.allowed = false;
    driver.grant = true;
    final uiService = ReminderService(driver: driver, clock: () => now);
    await uiService.initialize();
    await uiService.bindUser('guest-1', registered: false);
    late BuildContext captured;
    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (ctx) {
        captured = ctx;
        return const Scaffold(body: SizedBox());
      }),
    ));
    unawaited(showNotificationPromptIfNeeded(captured, service: uiService));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notif-prompt-allow')));
    await tester.pumpAndSettle();
    expect(uiService.permitted, isTrue);
    expect(uiService.preferences.continueWatching, isTrue);
    expect(uiService.preferences.recommendations, isTrue);
    expect(uiService.prompted, isTrue);
    await tester.pumpWidget(const SizedBox());
    uiService.dispose();
  });
}
