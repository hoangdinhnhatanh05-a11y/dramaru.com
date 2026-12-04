import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import '../config.dart';
import 'notification_driver.dart';
import 'reminder_plan.dart';

class ReminderService extends ChangeNotifier {
  ReminderService({
    required this.driver,
    DateTime Function()? clock,
    this.onRemoteSync,
  }) : _clock = clock ?? DateTime.now;

  final NotificationDriver driver;
  final DateTime Function() _clock;
  Future<void> Function(ReminderService service, String timezone)? onRemoteSync;

  static const storageKey = 'local_reminders_v1';
  static const promptedKey = 'local_reminders_prompted_v1';

  SharedPreferences? _storage;
  Future<void> _queue = Future.value();
  final pendingTap = ValueNotifier<ReminderTarget?>(null);

  ReminderPreferences preferences = const ReminderPreferences();
  WatchReminder? watch;
  List<RecommendationReminder> recommendations = const [];
  DateTime? _nextRewardAt;
  String? userId;
  bool isRegistered = false;
  bool prompted = false;
  bool ready = false;
  bool permitted = false;
  bool failed = false;
  int _epoch = 0;

  Future<void> initialize() async {
    try {
      _storage = await SharedPreferences.getInstance();
      prompted = _storage!.getBool(promptedKey) == true;
      final saved = _storage!.getString(storageKey);
      if (saved != null) {
        try {
          final data = jsonDecode(saved) as Map<String, dynamic>;
          userId = data['user'] as String?;
          isRegistered = data['registered'] != false;
          preferences = ReminderPreferences.fromJson(
              (data['preferences'] as Map?)?.cast<String, dynamic>() ??
                  const {});
          watch = data['watch'] == null
              ? null
              : WatchReminder.fromJson(
                  (data['watch'] as Map).cast<String, dynamic>());
          final rawRecos = data['recommendations'];
          recommendations = rawRecos is List
              ? rawRecos
                  .whereType<Map>()
                  .map((e) =>
                      RecommendationReminder.fromJson(e.cast<String, dynamic>()))
                  .toList()
              : const [];
          _nextRewardAt = DateTime.tryParse(data['reward_at'] ?? '');
        } catch (_) {
          userId = null;
          isRegistered = false;
          preferences = const ReminderPreferences();
          watch = null;
          recommendations = const [];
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

  Future<void> bindUser(String? id, {bool registered = true}) {
    if (id == userId && registered == isRegistered) return Future.value();
    final upgradingGuest =
        userId != null && !isRegistered && id != null && registered;
    _epoch++;
    userId = id;
    isRegistered = id != null && registered;
    if (!upgradingGuest) {
      preferences = const ReminderPreferences();
      watch = null;
      recommendations = const [];
      _nextRewardAt = null;
    } else {
      _nextRewardAt = null;
    }
    if (pendingTap.value?.userId != id) pendingTap.value = null;
    notifyListeners();
    return _run(() async {
      await _cancelAll();
      await _save();
      if (upgradingGuest) {
        await _rebuild();
      } else {
        await _syncRemote('Europe/Moscow');
      }
    });
  }

  Future<void> refresh() => _run(() async {
        permitted = await driver.permitted();
        await _rebuild();
      });

  Future<void> markPrompted() async {
    prompted = true;
    await _storage?.setBool(promptedKey, true);
    notifyListeners();
  }

  // If the viewer already granted OS notification permission and never
  // explicitly turned categories off, enable all categories automatically.
  Future<void> autoEnableIfPermitted() => _run(() async {
        if (userId == null || preferences.configured) return;
        permitted = await driver.permitted();
        if (!permitted) return;
        preferences = ReminderPreferences.allEnabled(
          hour: preferences.hour,
          minute: preferences.minute,
        );
        prompted = true;
        await _storage?.setBool(promptedKey, true);
        await _save();
        await _rebuild();
      });

  // 1-tap opt-in: request OS permission (if needed) and turn on every category.
  Future<bool> enableAll() async {
    final epoch = _epoch;
    if (userId == null || !ready) return false;
    var granted = false;
    await _run(() async {
      if (epoch != _epoch) return;
      prompted = true;
      await _storage?.setBool(promptedKey, true);
      permitted = await driver.permitted();
      if (!permitted) permitted = await driver.requestPermission();
      if (epoch != _epoch) return;
      if (!permitted) return;
      granted = true;
      preferences = ReminderPreferences.allEnabled(
        hour: preferences.hour,
        minute: preferences.minute,
      );
      await _save();
      await _rebuild();
    });
    return granted;
  }

  Future<void> setPreferences(ReminderPreferences value) async {
    final epoch = _epoch;
    if (userId == null || !ready) return;
    await _run(() async {
      if (epoch != _epoch) return;
      final enabling = (value.rewards && !preferences.rewards) ||
          (value.continueWatching && !preferences.continueWatching) ||
          (value.recommendations && !preferences.recommendations);
      if (enabling) {
        permitted = await driver.permitted();
        if (!permitted) permitted = await driver.requestPermission();
        if (epoch != _epoch) return;
        if (!permitted) return;
        prompted = true;
        await _storage?.setBool(promptedKey, true);
      }
      preferences = value.copyWith(configured: true);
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

  // Seed continue-watching reminder from server watch history (e.g. watched on
  // web or another phone) without overwriting a fresher local device watch.
  Future<void> seedWatchIfEmpty(String? owner, WatchReminder? value) =>
      _run(() async {
        if (owner == null || owner != userId || value == null) return;
        if (watch != null && !value.watchedAt.isAfter(watch!.watchedAt)) return;
        watch = value;
        await _save();
        await _rebuild(onlyContinue: true);
      });

  Future<void> updateRecommendations(
    String? owner,
    List<RecommendationReminder> items,
  ) =>
      _run(() async {
        if (owner == null || owner != userId) return;
        final seen = <String>{};
        final deduped = <RecommendationReminder>[];
        for (final item in items) {
          if (item.dramaId.isEmpty || !seen.add(item.dramaId)) continue;
          deduped.add(item);
          if (deduped.length == 10) break;
        }
        recommendations = deduped;
        await _save();
        await _rebuild(onlyRecommendations: true);
      });

  Future<void> _save() async {
    if (userId == null) {
      await _storage?.remove(storageKey);
    } else {
      await _storage?.setString(
        storageKey,
        jsonEncode({
          'user': userId,
          'registered': isRegistered,
          'preferences': preferences.toJson(),
          'watch': watch?.toJson(),
          'recommendations': recommendations.map((r) => r.toJson()).toList(),
          'reward_at': _nextRewardAt?.toUtc().toIso8601String(),
        }),
      );
    }
  }

  Future<void> _cancelContinue() async {
    for (var i = 0; i < continueReminderStages.length; i++) {
      await driver.cancel(continueReminderId + i);
    }
  }

  Future<void> _cancelRecommendations() async {
    for (var i = 0; i < recommendationMaxCount; i++) {
      await driver.cancel(recommendationReminderBase + i);
    }
  }

  Future<void> _cancelAll() async {
    for (var i = 0; i < rewardHorizonDays; i++) {
      await driver.cancel(rewardReminderBase + i);
    }
    await _cancelContinue();
    await _cancelRecommendations();
    await driver.cancel(previewReminderId);
  }

  Future<void> _syncRemote(String timezone) async {
    final cb = onRemoteSync;
    if (cb == null) return;
    try {
      await cb(this, timezone);
    } catch (_) {}
  }

  Future<void> _rebuild({
    bool onlyContinue = false,
    bool onlyRecommendations = false,
  }) async {
    final epoch = _epoch;
    if (onlyContinue) {
      await _cancelContinue();
    } else if (onlyRecommendations) {
      await _cancelRecommendations();
    } else {
      await _cancelAll();
    }
    if (epoch != _epoch) return;
    final location = await driver.location();
    if (epoch != _epoch) return;

    if (!onlyContinue && !onlyRecommendations) {
      await _syncRemote(location.name);
      if (epoch != _epoch) return;
    }
    if (!permitted || userId == null) return;

    final plan = planReminders(
      now: _clock(),
      location: location,
      userId: userId!,
      preferences: preferences,
      rewardsAvailable: dailyRewardsEnabled && isRegistered,
      nextRewardAt: _nextRewardAt,
      watch: watch,
      recommendations: recommendations,
    );
    for (final reminder in plan) {
      if (epoch != _epoch) return;
      final isCont = reminder.target.kind == ReminderKind.continueWatching;
      final isReco = reminder.target.kind == ReminderKind.recommendation;
      if (onlyContinue && !isCont) continue;
      if (onlyRecommendations && !isReco) continue;
      await driver.schedule(reminder);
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
            _clock().add(const Duration(seconds: 10)),
            location,
          ),
          ReminderTarget(ReminderKind.preview, userId!),
        ));
      });
}

final reminders = ReminderService(driver: LocalNotificationDriver());
