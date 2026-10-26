import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../localization/app_localizations_ru.dart';
import 'reminder_plan.dart';

abstract class NotificationDriver {
  Future<String?> initialize(void Function(String?) onTap);
  Future<tz.Location> location();
  Future<bool> permitted();
  Future<bool> requestPermission();
  Future<bool> openSettings();
  Future<void> cancel(int id);
  Future<void> schedule(PlannedReminder reminder);
}

class LocalNotificationDriver implements NotificationDriver {
  final _plugin = FlutterLocalNotificationsPlugin();
  final _text = AppLocalizationsRu();
  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<String?> initialize(void Function(String?) onTap) async {
    tzdata.initializeTimeZones();
    await _plugin.initialize(
        settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_notification'),
            iOS: DarwinInitializationSettings(
                requestAlertPermission: false,
                requestBadgePermission: false,
                requestSoundPermission: false,
                defaultPresentAlert: false,
                defaultPresentSound: false,
                defaultPresentBadge: false,
                defaultPresentBanner: false,
                defaultPresentList: false)),
        onDidReceiveNotificationResponse: (response) =>
            onTap(response.payload));
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? launch?.notificationResponse?.payload
        : null;
  }

  @override
  Future<tz.Location> location() async =>
      tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier);

  @override
  Future<bool> permitted() async => Platform.isIOS
      ? (await _ios?.checkPermissions())?.isEnabled ?? false
      : await _android?.areNotificationsEnabled() ?? false;

  @override
  Future<bool> requestPermission() async => Platform.isIOS
      ? await _ios?.requestPermissions(alert: true, sound: true) ?? false
      : await _android?.requestNotificationsPermission() ?? false;

  @override
  Future<bool> openSettings() async => Platform.isIOS
      ? await _ios?.openAppNotificationSettings() ?? false
      : await _android?.openAppNotificationSettings() ?? false;

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> schedule(PlannedReminder reminder) {
    final kind = reminder.target.kind;
    final reward = kind == ReminderKind.reward;
    return _plugin.zonedSchedule(
        id: reminder.id,
        scheduledDate: reminder.when,
        title: switch (kind) {
          ReminderKind.reward => _text.notificationRewardTitle,
          ReminderKind.continueWatching => _text.notificationContinueTitle,
          ReminderKind.preview => _text.notificationPreviewTitle,
        },
        body: switch (kind) {
          ReminderKind.reward => _text.notificationRewardBody,
          ReminderKind.continueWatching => _text.notificationContinueBody,
          ReminderKind.preview => _text.notificationPreviewBody,
        },
        payload: reminder.target.encode(),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
                reward ? 'daily_rewards' : 'watch_reminders',
                reward
                    ? _text.notificationsRewards
                    : _text.notificationsContinue,
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
                icon: 'ic_notification',
                visibility: NotificationVisibility.private),
            iOS: const DarwinNotificationDetails(
                presentAlert: false,
                presentBanner: false,
                presentList: false,
                presentSound: false,
                presentBadge: false)));
  }
}
