import 'package:flutter/foundation.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'reminder_service.dart';
import 'progress_sync.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

class CheckinStatus {
  CheckinStatus.fromJson(Map<String, dynamic> json)
      : claimedToday = json['claimed_today'] as bool? ?? false,
        streak = json['streak'] as int? ?? 0,
        rewards = (json['rewards'] as List? ?? const []).cast<int>(),
        nextIndex = json['next_index'] as int? ?? 0,
        nextReward = json['next_reward'] as int? ?? 0,
        nextClaimAt = DateTime.tryParse(json['next_claim_at'] as String? ?? '');

  final bool claimedToday;
  final int streak;
  final List<int> rewards;
  final int nextIndex;
  final int nextReward;
  final DateTime? nextClaimAt;
}

class ContinueItem {
  ContinueItem.fromJson(Map<String, dynamic> json)
      : dramaMeta = DramaMeta.fromJson(json['drama_meta']),
        episodeNumber = json['episode_number'] as int? ?? 1,
        positionSeconds = json['position_seconds'] as int? ?? 0,
        updatedAt = DateTime.tryParse(json['updated_at'] as String? ?? '');

  final DramaMeta dramaMeta;
  final int episodeNumber;
  final int positionSeconds;
  final DateTime? updatedAt;
}

class CoinTransaction {
  CoinTransaction.fromJson(Map<String, dynamic> json)
      : amount = json['amount'] as int,
        reason = json['reason'] as String,
        createdAt = DateTime.parse(json['created_at'] as String).toLocal();

  // signup_bonus, checkin, purchase, unlock (labels: TransactionsPage)
  final int amount;
  final String reason;
  final DateTime createdAt;
}

// Viewer library: check-in, favorites ("Мой список"), watch progress, search.
class _Library {
  _Library() {
    progressSync.changes.addListener(() => changes.value++);
  }
  int _checkinRevision = 0;
  // bumped whenever favorites or progress change, so lists can reload
  final ValueNotifier<int> changes = ValueNotifier(0);

  // Saved lists come back whatever the age rating (a drama may have been
  // added on the website): 18+ ones are dropped where they are unavailable.
  List<DramaMeta> _dramas(dynamic res) => res is List
      ? res
          .map((e) => DramaMeta.fromJson(e as Map<String, dynamic>))
          .where((d) => adultContentAvailable || !d.isAdult)
          .toList()
      : [];

  Future<CheckinStatus> checkinStatus() async {
    account.requireRegistered();
    final owner = account.userId;
    final revision = _checkinRevision;
    final status =
        CheckinStatus.fromJson(await Request.rpc('get_checkin_status'));
    if (revision == _checkinRevision) {
      await reminders.updateReward(owner, status.nextClaimAt);
    }
    return status;
  }

  // returns the coins received
  Future<int> claimCheckin() async {
    if (!dailyRewardsEnabled) throw StateError('Daily rewards are disabled');
    account.requireRegistered();
    final owner = account.userId;
    final res = await Request.rpc('claim_daily_checkin');
    if (owner != account.userId) throw StateError('Account changed');
    _checkinRevision++;
    await reminders.rewardClaimed(owner);
    if (owner == account.userId) account.setCoins(res['coins'] as int);
    return res['reward'] as int;
  }

  Future<bool> isFavorite(String dramaId) async =>
      account.isRegistered &&
      await Request.rpc('is_favorite', {'p_drama_id': dramaId}) == true;

  Future<bool> toggleFavorite(String dramaId) async {
    account.requireRegistered();
    final res = await Request.rpc('toggle_favorite', {'p_drama_id': dramaId});
    changes.value++;
    return res['is_favorite'] == true;
  }

  Future<List<DramaMeta>> myList() async =>
      account.isRegistered ? _dramas(await Request.rpc('get_my_list')) : [];

  Future<List<ContinueItem>> continueWatching() async {
    if (!account.isRegistered) return [];
    final res = await Request.rpc('get_continue_watching');
    return res is List
        ? res
            .map((e) => ContinueItem.fromJson(e as Map<String, dynamic>))
            .where((e) => adultContentAvailable || !e.dramaMeta.isAdult)
            .toList()
        : [];
  }

  Future<ContinueItem?> progress(DramaMeta dramaMeta) async {
    if (!account.isRegistered) return null;
    final owner = account.userId;
    final pending = progressSync.queue.owner == owner
        ? progressSync.queue.pending(dramaMeta.dramaId!)
        : null;
    dynamic res;
    try {
      res = await Request.rpc(
          'get_drama_progress', {'p_drama_id': dramaMeta.dramaId});
    } catch (_) {
      if (pending == null) rethrow;
    }
    if (owner != account.userId) return null;
    final serverAt = res is Map
        ? DateTime.tryParse(res['updated_at'] as String? ?? '')
        : null;
    if (pending != null &&
        (serverAt == null || pending.watchedAt.isAfter(serverAt))) {
      return ContinueItem.fromJson({
        'drama_meta': dramaMeta.toJson(),
        'episode_number': pending.episode,
        'position_seconds': pending.seconds
      });
    }
    if (res is! Map<String, dynamic>) {
      return null;
    }
    return ContinueItem.fromJson({'drama_meta': dramaMeta.toJson(), ...res});
  }

  Future<void> saveProgress(String dramaId, int episode, int seconds,
      {required String owner}) async {
    await progressSync.save(owner, dramaId, episode, seconds);
  }

  // 18+ dramas only when the viewer turned them on (ageGate.showAdult)
  Future<List<DramaMeta>> search(String query) async =>
      _dramas(await Request.rpc('search_dramas', {
        'p_query': query,
        'p_include_adult': await ageGate.includeAdult(),
      }));

  Future<List<CoinTransaction>> transactions() async {
    if (!account.isRegistered) return [];
    final rows = await Supabase.instance.client
        .from('coin_transactions')
        .select('amount, reason, created_at')
        .order('created_at', ascending: false)
        .limit(100);
    return rows.map(CoinTransaction.fromJson).toList();
  }
}

final library = _Library();
