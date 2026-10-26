import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import '../config.dart';
import 'notification_driver.dart';
import 'reminder_plan.dart';

class ReminderService extends ChangeNotifier {
  ReminderService({required this.driver, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final NotificationDriver driver;
  final DateTime Function() _clock;
  static const storageKey = 'local_reminders_v1';
  SharedPreferences? _storage;
  Future<void> _queue = Future.value();
  final pendingTap = ValueNotifier<ReminderTarget?>(null);
  ReminderPreferences preferences = const ReminderPreferences();
  WatchReminder? watch;
  DateTime? _nextRewardAt;
  String? userId;
  bool ready = false;
  bool permitted = false;
  bool failed = false;
  int _epoch = 0;

  Future<void> initialize() async {
    try {
      _storage = await SharedPreferences.getInstance();
      final saved = _storage!.getString(storageKey);
      if (saved != null) {
        try {
          final data = jsonDecode(saved) as Map<String, dynamic>;
          userId = data['user'] as String?;
          preferences = ReminderPreferences.fromJson(data['preferences']);
          watch = data['watch'] == null
              ? null
              : WatchReminder.fromJson(data['watch']);
          _nextRewardAt = DateTime.tryParse(data['reward_at'] ?? '');
        } catch (_) {
          userId = null;
          preferences = const ReminderPreferences();
          watch = null;
          _nextRewardAt = null;
        }
      }
      final payload = await driver.initialize(receiveTap);
      ready = true;
      permitted = await driver.permitted();
      if (payload != null) receiveTap(payload);
    } catch (_) {
      failed = true;
    }
    notifyListeners();
  }

  void receiveTap(String? payload) {
    final target = ReminderTarget.decode(payload);
    if (target != null) pendingTap.value = target;
  }

  // Serialize native scheduling and storage. An account change invalidates
  // in-flight work immediately, then removes all old requests before new ones.
  Future<void> _run(Future<void> Function() action) {
    final next = _queue.then((_) async {
      if (!ready) return;
      try {
        await action();
        failed = false;
      } catch (_) {
        failed = true;
      }
      notifyListeners();
    });
    _queue = next;
    return next;
  }

  Future<void> bindUser(String? id) {
    if (id == userId) return Future.value();
    _epoch++;
    userId = id;
    preferences = const ReminderPreferences();
    watch = null;
    _nextRewardAt = null;
    if (pendingTap.value?.userId != id) pendingTap.value = null;
    notifyListeners();
    return _run(() async {
      await _cancelAll();
      await _save();
    });
  }

  Future<void> refresh() => _run(() async {
        permitted = await driver.permitted();
        await _rebuild();
      });

  // Permission prompts happen only after a viewer turns a switch on.
  Future<void> setPreferences(ReminderPreferences value) async {
    final epoch = _epoch;
    if (userId == null || !ready) return;
    await _run(() async {
      if (epoch != _epoch) return;
      if ((value.rewards && !preferences.rewards) ||
          (value.continueWatching && !preferences.continueWatching)) {
        permitted = await driver.permitted();
        if (!permitted) permitted = await driver.requestPermission();
        if (epoch != _epoch) return;
        if (!permitted) return;
      }
      preferences = value;
      await _save();
      await _rebuild();
    });
  }

  Future<void> updateReward(String? owner, DateTime? availableAt) =>
      _run(() async {
        if (owner == null || owner != userId || availableAt == null) return;
        _nextRewardAt = availableAt;
        await _save();
        await _rebuild();
      });

  // Cancel today's reminder immediately, even if refreshing server status
  // fails after a successful claim. The next status replaces this fallback.
  Future<void> rewardClaimed(String? owner) =>
      updateReward(owner, _clock().add(const Duration(hours: 24)));

  Future<void> recordWatch(String? owner, WatchReminder? value) =>
      _run(() async {
        if (owner == null || owner != userId) return;
        watch = value;
        await _save();
        await _rebuild(onlyContinue: true);
      });

  Future<void> _save() async {
    if (userId == null) {
      await _storage?.remove(storageKey);
    } else {
      await _storage?.setString(
          storageKey,
          jsonEncode({
            'user': userId,
            'preferences': preferences.toJson(),
            'watch': watch?.toJson(),
            'reward_at': _nextRewardAt?.toUtc().toIso8601String()
          }));
    }
  }

  Future<void> _cancelAll() async {
    for (var i = 0; i < rewardHorizonDays; i++) {
      await driver.cancel(rewardReminderBase + i);
    }
    await driver.cancel(continueReminderId);
    await driver.cancel(previewReminderId);
  }

  Future<void> _rebuild({bool onlyContinue = false}) async {
    final epoch = _epoch;
    if (onlyContinue) {
      await driver.cancel(continueReminderId);
    } else {
      await _cancelAll();
    }
    if (epoch != _epoch || !permitted || userId == null) return;
    final location = await driver.location();
    final plan = planReminders(
        now: _clock(),
        location: location,
        userId: userId!,
        preferences: preferences,
        rewardsAvailable: dailyRewardsEnabled,
        nextRewardAt: _nextRewardAt,
        watch: watch);
    for (final reminder in plan) {
      if (epoch != _epoch) return;
      if (!onlyContinue || reminder.id == continueReminderId) {
        await driver.schedule(reminder);
      }
    }
  }

  Future<void> preview() => _run(() async {
        if (userId == null || !permitted) return;
        final epoch = _epoch;
        final location = await driver.location();
        if (epoch != _epoch || userId == null) return;
        await driver.schedule(PlannedReminder(
            previewReminderId,
            tz.TZDateTime.from(
                _clock().add(const Duration(seconds: 10)), location),
            ReminderTarget(ReminderKind.preview, userId!)));
      });
}

final reminders = ReminderService(driver: LocalNotificationDriver());
