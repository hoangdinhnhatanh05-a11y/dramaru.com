import 'dart:convert';
import 'package:timezone/timezone.dart' as tz;

enum ReminderKind { reward, continueWatching, preview }

class ReminderPreferences {
  const ReminderPreferences(
      {this.rewards = false,
      this.continueWatching = false,
      this.hour = 20,
      this.minute = 0});
  final bool rewards;
  final bool continueWatching;
  final int hour;
  final int minute;

  ReminderPreferences copyWith(
          {bool? rewards, bool? continueWatching, int? hour, int? minute}) =>
      ReminderPreferences(
          rewards: rewards ?? this.rewards,
          continueWatching: continueWatching ?? this.continueWatching,
          hour: hour ?? this.hour,
          minute: minute ?? this.minute);

  Map<String, dynamic> toJson() => {
        'rewards': rewards,
        'continue': continueWatching,
        'hour': hour,
        'minute': minute
      };
  factory ReminderPreferences.fromJson(Map<String, dynamic> json) =>
      ReminderPreferences(
          rewards: json['rewards'] == true,
          continueWatching: json['continue'] == true,
          hour: (json['hour'] as int? ?? 20).clamp(0, 23),
          minute: (json['minute'] as int? ?? 0).clamp(0, 59));
}

class WatchReminder {
  const WatchReminder(
      {required this.dramaId,
      required this.episode,
      required this.seconds,
      required this.watchedAt});
  final String dramaId;
  final int episode;
  final int seconds;
  final DateTime watchedAt;
  Map<String, dynamic> toJson() => {
        'drama': dramaId,
        'episode': episode,
        'seconds': seconds,
        'watched_at': watchedAt.toUtc().toIso8601String()
      };
  factory WatchReminder.fromJson(Map<String, dynamic> json) => WatchReminder(
      dramaId: json['drama'] as String,
      episode: json['episode'] as int,
      seconds: json['seconds'] as int,
      watchedAt: DateTime.parse(json['watched_at'] as String));
}

// Only routing identifiers, never credentials, media URLs or account email.
class ReminderTarget {
  const ReminderTarget(this.kind, this.userId, {this.dramaId});
  final ReminderKind kind;
  final String userId;
  final String? dramaId;
  String encode() => jsonEncode({
        'v': 1,
        'kind': kind.name,
        'user': userId,
        if (dramaId != null) 'drama': dramaId
      });
  static ReminderTarget? decode(String? payload) {
    try {
      final json = jsonDecode(payload!) as Map<String, dynamic>;
      if (json['v'] != 1 ||
          json['user'] is! String ||
          (json['user'] as String).isEmpty) {
        return null;
      }
      final kind = ReminderKind.values.byName(json['kind'] as String);
      final drama = json['drama'] as String?;
      if (kind == ReminderKind.continueWatching &&
          (drama == null || drama.isEmpty)) {
        return null;
      }
      return ReminderTarget(kind, json['user'] as String, dramaId: drama);
    } catch (_) {
      return null;
    }
  }
}

class PlannedReminder {
  const PlannedReminder(this.id, this.when, this.target);
  final int id;
  final tz.TZDateTime when;
  final ReminderTarget target;
}

const rewardReminderBase = 4100;
const continueReminderId = 4200;
const previewReminderId = 4300;
const rewardHorizonDays = 14;

// One-shot requests keep claim cancellation precise and stay below iOS's
// pending-request limit. Each app visit replenishes the next two weeks.
List<PlannedReminder> planReminders(
    {required DateTime now,
    required tz.Location location,
    required String userId,
    required ReminderPreferences preferences,
    required bool rewardsAvailable,
    DateTime? nextRewardAt,
    WatchReminder? watch}) {
  final result = <PlannedReminder>[];
  final localNow = tz.TZDateTime.from(now, location);
  if (preferences.rewards && rewardsAvailable && nextRewardAt != null) {
    for (var day = 0; day <= rewardHorizonDays; day++) {
      final when = tz.TZDateTime(location, localNow.year, localNow.month,
          localNow.day + day, preferences.hour, preferences.minute);
      if (!when.isAfter(now.add(const Duration(minutes: 1))) ||
          when.isBefore(nextRewardAt)) {
        continue;
      }
      result.add(PlannedReminder(rewardReminderBase + result.length, when,
          ReminderTarget(ReminderKind.reward, userId)));
      if (result.length == rewardHorizonDays) break;
    }
  }
  if (preferences.continueWatching && watch != null) {
    var when = tz.TZDateTime.from(
        watch.watchedAt.add(const Duration(hours: 24)), location);
    // Quiet hours for automatic viewing reminders: 21:00–10:00.
    if (when.hour < 10) {
      when = tz.TZDateTime(location, when.year, when.month, when.day, 10);
    } else if (when.hour >= 21) {
      when = tz.TZDateTime(location, when.year, when.month, when.day + 1, 10);
    }
    // Never resurrect a reminder that has already fired or replay old history.
    if (when.isAfter(now)) {
      // Keep a reasonable gap when both reminders would arrive together.
      for (final reward in result) {
        if (reward.when.difference(when).abs() < const Duration(hours: 2)) {
          when = reward.when.add(const Duration(hours: 2));
          if (when.hour >= 21 || when.hour < 10) {
            when = tz.TZDateTime(location, when.year, when.month,
                when.day + (when.hour >= 21 ? 1 : 0), 10);
          }
        }
      }
      result.add(PlannedReminder(
          continueReminderId,
          when,
          ReminderTarget(ReminderKind.continueWatching, userId,
              dramaId: watch.dramaId)));
    }
  }
  return result;
}
