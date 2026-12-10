import 'dart:convert';
import 'package:timezone/timezone.dart' as tz;

enum ReminderKind { reward, continueWatching, recommendation, campaign, preview }

enum ReminderSlot { morning, lunch, dinner, bedtime }

class ReminderPreferences {
  const ReminderPreferences({
    this.rewards = false,
    this.continueWatching = false,
    this.recommendations = false,
    this.configured = false,
    this.hour = 20,
    this.minute = 0,
  });

  factory ReminderPreferences.allEnabled({int hour = 20, int minute = 0}) =>
      ReminderPreferences(
        rewards: true,
        continueWatching: true,
        recommendations: true,
        configured: true,
        hour: hour,
        minute: minute,
      );

  final bool rewards;
  final bool continueWatching;
  final bool recommendations;
  final bool configured;
  final int hour;
  final int minute;

  bool get anyEnabled => rewards || continueWatching || recommendations;

  String get formattedTime =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  ReminderPreferences copyWith({
    bool? rewards,
    bool? continueWatching,
    bool? recommendations,
    bool? configured,
    int? hour,
    int? minute,
  }) =>
      ReminderPreferences(
        rewards: rewards ?? this.rewards,
        continueWatching: continueWatching ?? this.continueWatching,
        recommendations: recommendations ?? this.recommendations,
        configured: configured ?? this.configured,
        hour: hour ?? this.hour,
        minute: minute ?? this.minute,
      );

  Map<String, dynamic> toJson() => {
        'rewards': rewards,
        'continue': continueWatching,
        'recommendations': recommendations,
        'configured': configured,
        'hour': hour,
        'minute': minute,
      };

  factory ReminderPreferences.fromJson(Map<String, dynamic> json) {
    final rewards = json['rewards'] == true;
    final cont = json['continue'] == true;
    final reco = json['recommendations'] == true;
    final configured = json['configured'] is bool
        ? json['configured'] == true
        : (rewards || cont || reco);
    return ReminderPreferences(
      rewards: rewards,
      continueWatching: cont,
      recommendations: reco,
      configured: configured,
      hour: (json['hour'] as int? ?? 20).clamp(0, 23),
      minute: (json['minute'] as int? ?? 0).clamp(0, 59),
    );
  }
}

class WatchReminder {
  const WatchReminder({
    required this.dramaId,
    required this.episode,
    required this.seconds,
    required this.watchedAt,
    this.title,
    this.isAdult = false,
  });

  final String dramaId;
  final int episode;
  final int seconds;
  final DateTime watchedAt;
  final String? title;
  final bool isAdult;

  Map<String, dynamic> toJson() => {
        'drama': dramaId,
        'episode': episode,
        'seconds': seconds,
        'watched_at': watchedAt.toUtc().toIso8601String(),
        if (title != null && title!.isNotEmpty && !isAdult) 'title': title,
        if (isAdult) 'adult': true,
      };

  factory WatchReminder.fromJson(Map<String, dynamic> json) {
    final adult = json['adult'] == true;
    return WatchReminder(
      dramaId: json['drama'] as String,
      episode: json['episode'] as int,
      seconds: json['seconds'] as int,
      watchedAt: DateTime.parse(json['watched_at'] as String),
      title: adult ? null : json['title'] as String?,
      isAdult: adult,
    );
  }
}

class RecommendationReminder {
  const RecommendationReminder({
    required this.dramaId,
    this.title,
    this.isAdult = false,
  });

  final String dramaId;
  final String? title;
  final bool isAdult;

  Map<String, dynamic> toJson() => {
        'drama': dramaId,
        if (title != null && title!.isNotEmpty && !isAdult) 'title': title,
        if (isAdult) 'adult': true,
      };

  factory RecommendationReminder.fromJson(Map<String, dynamic> json) {
    final adult = json['adult'] == true;
    return RecommendationReminder(
      dramaId: json['drama'] as String,
      title: adult ? null : json['title'] as String?,
      isAdult: adult,
    );
  }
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
        if (dramaId != null) 'drama': dramaId,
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
      if ((kind == ReminderKind.continueWatching ||
              kind == ReminderKind.recommendation) &&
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
  const PlannedReminder(
    this.id,
    this.when,
    this.target, {
    this.displayTitle,
    this.episode,
    this.isAdult = false,
    this.stageDays,
    this.slot,
  });

  final int id;
  final tz.TZDateTime when;
  final ReminderTarget target;
  final String? displayTitle;
  final int? episode;
  final bool isAdult;
  final int? stageDays;
  final ReminderSlot? slot;
}

const rewardReminderBase = 4100;
const continueReminderId = 4200;
// Stage 0 = same-day +4h follow-up, followed by 1d, 3d, and 7d reminders.
const continueReminderStages = [0, 1, 3, 7];
const previewReminderId = 4300;
const recommendationReminderBase = 4400;
const recommendationMaxCount = 16;
const rewardHorizonDays = 14;

const _primeSlots = <(int, int, ReminderSlot)>[
  (10, 15, ReminderSlot.morning),
  (12, 45, ReminderSlot.lunch),
  (18, 0, ReminderSlot.dinner),
  (22, 0, ReminderSlot.bedtime),
];

String? _safeTitle(String? raw, bool isAdult) {
  if (isAdult) return null;
  final trimmed = raw?.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed.length > 70 ? '${trimmed.substring(0, 69)}…' : trimmed;
}

tz.TZDateTime _avoidQuietHours(tz.TZDateTime when, tz.Location location) {
  if (when.hour < 10) {
    return tz.TZDateTime(location, when.year, when.month, when.day, 10);
  }
  if (when.hour > 22 || (when.hour == 22 && when.minute > 45)) {
    return tz.TZDateTime(location, when.year, when.month, when.day + 1, 10);
  }
  return when;
}

bool _hasConflict(tz.TZDateTime candidate, List<PlannedReminder> existing) {
  for (final other in existing) {
    if (other.when.difference(candidate).abs() < const Duration(hours: 2)) {
      return true;
    }
  }
  return false;
}

tz.TZDateTime _avoidConflicts(
  tz.TZDateTime initial,
  List<PlannedReminder> existing,
  tz.Location location,
) {
  var when = _avoidQuietHours(initial, location);
  for (var pass = 0; pass < 8; pass++) {
    var shifted = false;
    for (final other in existing) {
      if (other.when.difference(when).abs() < const Duration(hours: 2)) {
        when = _avoidQuietHours(
            other.when.add(const Duration(hours: 2)), location);
        shifted = true;
      }
    }
    if (!shifted) break;
  }
  return when;
}

// One-shot requests keep claim cancellation precise and stay well below iOS's
// 64 pending-request limit (max 14 reward + 4 continue + 16 reco + 1 preview = 35).
List<PlannedReminder> planReminders({
  required DateTime now,
  required tz.Location location,
  required String userId,
  required ReminderPreferences preferences,
  required bool rewardsAvailable,
  DateTime? nextRewardAt,
  WatchReminder? watch,
  List<RecommendationReminder> recommendations = const [],
}) {
  final result = <PlannedReminder>[];
  final localNow = tz.TZDateTime.from(now, location);

  // 1. Daily rewards (up to 14 days ahead, registered users only via rewardsAvailable).
  if (preferences.rewards && rewardsAvailable && nextRewardAt != null) {
    for (var day = 0; day <= rewardHorizonDays; day++) {
      final when = tz.TZDateTime(location, localNow.year, localNow.month,
          localNow.day + day, preferences.hour, preferences.minute);
      if (!when.isAfter(now.add(const Duration(minutes: 1))) ||
          when.isBefore(nextRewardAt)) {
        continue;
      }
      result.add(PlannedReminder(
        rewardReminderBase + result.length,
        when,
        ReminderTarget(ReminderKind.reward, userId),
      ));
      if (result.length == rewardHorizonDays) break;
    }
  }

  // 2. Continue watching: same-day +4h (stage 0) + 1d / 3d / 7d follow-up cadence.
  //    Never expose 18+ titles.
  if (preferences.continueWatching && watch != null) {
    final safeWatchTitle = _safeTitle(watch.title, watch.isAdult);
    for (var i = 0; i < continueReminderStages.length; i++) {
      final stageDays = continueReminderStages[i];
      final offset = stageDays == 0
          ? const Duration(hours: 4)
          : Duration(days: stageDays);
      var when = tz.TZDateTime.from(watch.watchedAt.add(offset), location);
      when = _avoidQuietHours(when, location);
      if (!when.isAfter(now)) continue;
      when = _avoidConflicts(when, result, location);
      result.add(PlannedReminder(
        continueReminderId + i,
        when,
        ReminderTarget(ReminderKind.continueWatching, userId,
            dramaId: watch.dramaId),
        displayTitle: safeWatchTitle,
        episode: watch.episode,
        isAdult: watch.isAdult,
        stageDays: stageDays,
      ));
    }
  }

  // 3. Four daily prime-time slots (morning 10:15, lunch 12:45, dinner 18:00, bedtime 22:00),
  //    starting right from today's remaining windows.
  if (preferences.recommendations && recommendations.isNotEmpty) {
    final candidates = recommendations
        .where((r) => r.dramaId.isNotEmpty && r.dramaId != watch?.dramaId)
        .toList();
    final pool = candidates.isNotEmpty ? candidates : recommendations;
    var scheduled = 0;
    for (var day = 0;
        day <= 14 && scheduled < recommendationMaxCount;
        day++) {
      for (final (hour, minute, slot) in _primeSlots) {
        if (scheduled >= recommendationMaxCount) break;
        final candidate = tz.TZDateTime(
          location,
          localNow.year,
          localNow.month,
          localNow.day + day,
          hour,
          minute,
        );
        if (!candidate.isAfter(now.add(const Duration(minutes: 30)))) continue;
        if (_hasConflict(candidate, result)) continue;
        final item = pool[scheduled % pool.length];
        result.add(PlannedReminder(
          recommendationReminderBase + scheduled,
          candidate,
          ReminderTarget(ReminderKind.recommendation, userId,
              dramaId: item.dramaId),
          displayTitle: _safeTitle(item.title, item.isAdult),
          isAdult: item.isAdult,
          slot: slot,
        ));
        scheduled++;
      }
    }
  }

  return result;
}
