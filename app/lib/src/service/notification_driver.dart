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
          defaultPresentAlert: true,
          defaultPresentSound: true,
          defaultPresentBadge: false,
          defaultPresentBanner: true,
          defaultPresentList: true,
        ),
      ),
      onDidReceiveNotificationResponse: (response) => onTap(response.payload),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? launch?.notificationResponse?.payload
        : null;
  }

  @override
  Future<tz.Location> location() async {
    try {
      return tz
          .getLocation((await FlutterTimezone.getLocalTimezone()).identifier);
    } catch (_) {
      return tz.getLocation('Europe/Moscow');
    }
  }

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

  (String, String) _copy(PlannedReminder reminder) {
    final kind = reminder.target.kind;
    final safeTitle = reminder.isAdult ? null : reminder.displayTitle;
    final hasTitle = safeTitle != null && safeTitle.isNotEmpty;
    return switch (kind) {
      ReminderKind.reward => (
          _text.notificationRewardTitle,
          _text.notificationRewardBody,
        ),
      ReminderKind.continueWatching => hasTitle
          ? (
              _text.notificationContinueNamedTitle(safeTitle),
              reminder.stageDays == 0
                  ? _text.notificationContinueSameDayBody(reminder.episode ?? 1)
                  : (reminder.stageDays ?? 1) >= 3
                      ? _text.notificationContinueFollowupBody(
                          reminder.episode ?? 1)
                      : _text
                          .notificationContinueNamedBody(reminder.episode ?? 1),
            )
          : (
              _text.notificationContinueTitle,
              _text.notificationContinueBody,
            ),
      ReminderKind.recommendation || ReminderKind.campaign => hasTitle
          ? switch (reminder.slot) {
              ReminderSlot.morning => (
                  _text.notificationRecoMorningTitle(safeTitle),
                  _text.notificationRecoMorningBody,
                ),
              ReminderSlot.lunch => (
                  _text.notificationRecoLunchTitle(safeTitle),
                  _text.notificationRecoLunchBody,
                ),
              ReminderSlot.dinner => (
                  _text.notificationRecoDinnerTitle(safeTitle),
                  _text.notificationRecoDinnerBody,
                ),
              ReminderSlot.bedtime => (
                  _text.notificationRecoBedtimeTitle(safeTitle),
                  _text.notificationRecoBedtimeBody,
                ),
              null => (
                  _text.notificationRecoNamedTitle(safeTitle),
                  _text.notificationRecoNamedBody,
                ),
            }
          : (
              _text.notificationRecoTitle,
              _text.notificationRecoBody,
            ),
      ReminderKind.preview => (
          _text.notificationPreviewTitle,
          _text.notificationPreviewBody,
        ),
    };
  }

  (String, String) _channel(ReminderKind kind) => switch (kind) {
        ReminderKind.reward => ('daily_rewards', _text.notificationsRewards),
        ReminderKind.recommendation ||
        ReminderKind.campaign =>
          ('recommendations', _text.notificationsRecommendations),
        ReminderKind.continueWatching ||
        ReminderKind.preview =>
          ('watch_reminders', _text.notificationsContinue),
      };

  @override
  Future<void> schedule(PlannedReminder reminder) {
    final (title, body) = _copy(reminder);
    final (channelId, channelName) = _channel(reminder.target.kind);
    return _plugin.zonedSchedule(
      id: reminder.id,
      scheduledDate: reminder.when,
      title: title,
      body: body,
      payload: reminder.target.encode(),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          icon: 'ic_notification',
          visibility: NotificationVisibility.private,
        ),
        // presentSound: true ensures UNNotificationContent.sound is set to
        // defaultSound so background notifications chime/vibrate on iOS.
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          presentBadge: false,
        ),
      ),
    );
  }
}
