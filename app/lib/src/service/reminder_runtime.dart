import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import '../solutions/minidrama/constants/api.dart';
import '../solutions/minidrama/meta/drama_meta.dart';
import '../solutions/minidrama/utils/request.dart';
import 'account_service.dart';
import 'age_gate_service.dart';
import 'consent_service.dart';
import 'library_service.dart';
import 'push_token_service.dart';
import 'reminder_plan.dart';
import 'reminder_service.dart';

// Kept for the process lifetime. No permission request, guest creation or
// network access before the existing consent gate grants access.
class ReminderRuntime with WidgetsBindingObserver {
  bool _started = false;

  // once: «Повторить» after a failed startup runs main() again
  void start() {
    if (_started) return;
    _started = true;
    reminders.onRemoteSync = (service, timezone) => pushTokens.sync(
          userId: service.userId,
          isRegistered: service.isRegistered,
          permitted: service.permitted,
          preferences: service.preferences,
          timezone: timezone,
        );
    unawaited(pushTokens.initialize(
      onTap: reminders.receiveTap,
      onTokenReceived: () => unawaited(reminders.refresh()),
    ));
    WidgetsBinding.instance.addObserver(this);
    consent.addListener(_sync);
    ageGate.addListener(_sync);
    Supabase.instance.client.auth.onAuthStateChange.listen((_) => _sync());
    _sync();
  }

  void _sync() {
    if (consent.status == ConsentStatus.checking) return;
    final hasConsent = consent.status == ConsentStatus.given;
    final owner = hasConsent ? account.userId : null;
    final registered = hasConsent && account.isRegistered;
    unawaited(
      reminders
          .bindUser(owner, registered: registered)
          .then((_) => _refresh(owner, registered)),
    );
  }

  Future<void> _refresh(String? owner, bool registered) async {
    await reminders.refresh();
    if (owner == null || owner != account.userId) return;
    await reminders.autoEnableIfPermitted();
    if (owner != account.userId) return;

    if (registered && dailyRewardsEnabled) {
      try {
        await library.checkinStatus();
      } catch (_) {}
    }

    if (registered) {
      await _syncServerWatch(owner);
    }
    await _syncRecommendations(owner);
  }

  Future<void> _syncServerWatch(String owner) async {
    try {
      final list = await library.continueWatching();
      if (owner != account.userId || list.isEmpty) return;
      for (final item in list) {
        final meta = item.dramaMeta;
        final id = meta.dramaId;
        if (id == null || id.isEmpty) continue;
        final total = meta.dramaLength ?? 0;
        // Skip clearly finished dramas when only episode count is available.
        if (total > 0 && item.episodeNumber > total) continue;
        await reminders.seedWatchIfEmpty(
          owner,
          WatchReminder(
            dramaId: id,
            episode: item.episodeNumber,
            seconds: item.positionSeconds,
            watchedAt: item.updatedAt ?? DateTime.now(),
            title: meta.dramaTitle,
            isAdult: meta.isAdult,
          ),
        );
        break;
      }
    } catch (_) {}
  }

  Future<void> _syncRecommendations(String owner) async {
    try {
      final includeAdult = adultContentAvailable && await ageGate.includeAdult();
      final dramas = <DramaMeta>[];
      if (consent.recommendationsEnabled.value) {
        try {
          final res = await Request.rpc('get_for_you', {
            'p_limit': 12,
            'p_include_adult': includeAdult,
          }).timeout(const Duration(seconds: 10));
          if (res is List) {
            dramas.addAll(res
                .whereType<Map>()
                .map((e) => DramaMeta.fromJson(e.cast<String, dynamic>())));
          }
        } catch (_) {}
      }
      if (dramas.length < 6) {
        final res = await Request.rpc(GET_DRAMA_CATALOG, {
          'p_sort': 'new',
          'p_tag': null,
          'p_offset': 0,
          'p_page_size': 12,
          'p_include_adult': includeAdult,
        }).timeout(const Duration(seconds: 10));
        if (res is List) {
          dramas.addAll(res
              .whereType<Map>()
              .map((e) => DramaMeta.fromJson(e.cast<String, dynamic>())));
        }
      }
      if (owner != account.userId || dramas.isEmpty) return;
      final items = dramas
          .where((d) =>
              d.dramaId != null &&
              d.dramaId!.isNotEmpty &&
              (adultContentAvailable || !d.isAdult))
          .map((d) => RecommendationReminder(
                dramaId: d.dramaId!,
                title: d.dramaTitle,
                isAdult: d.isAdult,
              ))
          .toList();
      if (items.isNotEmpty) {
        await reminders.updateRecommendations(owner, items);
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }
}

final reminderRuntime = ReminderRuntime();
