import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

// Server price list for unlocking episodes of one drama. The app only shows
// it; unlock_episodes() recomputes the price before taking coins.
class UnlockQuote {
  final int episodePrice;
  final int lockedCount;
  final int allPrice;
  final double discount;
  final int coins;
  final bool isVip;

  UnlockQuote.fromJson(Map<String, dynamic> json)
      : episodePrice = json['episode_price'] as int? ?? 0,
        lockedCount = json['locked_count'] as int? ?? 0,
        allPrice = json['all_price'] as int? ?? 0,
        discount = (json['discount'] as num?)?.toDouble() ?? 1,
        coins = json['coins'] as int? ?? 0,
        isVip = json['is_vip'] as bool? ?? false;

  // the partial option unlocks the next episodes, like getNext10UnlockVid()
  static const int partialNumber = 10;

  int get partialCount =>
      lockedCount < partialNumber ? lockedCount : partialNumber;

  // mirrors _bulk_price() in the backend; the price shown for the partial
  // option and sent as the most the server may charge for it
  int get partialPrice =>
      partialCount == lockedCount ? allPrice : partialCount * episodePrice;
}

class DramaService {
  DramaService({required this.dramaId});
  final String dramaId;
  final List<DramaItem> _dramaList = [];

  get dramaList => _dramaList;
  get dramaNeedPay => _dramaList.any((x) => x.videoMeta.vip == true);

  List<String> getAllUnlockVid() {
    final allUnlockList = _dramaList
        .where((element) => element.videoMeta.vip == true)
        .map((e) => e.videoMeta.vid as String)
        .toList();
    return allUnlockList;
  }

  List<String> getNext10UnlockVid() {
    final allUnlockList = getAllUnlockVid();
    return allUnlockList.sublist(
        0, allUnlockList.length < 10 ? allUnlockList.length : 10);
  }

  DramaItem? getDramaItemByIndex(int index) {
    if (index >= 0 && index < _dramaList.length) {
      return _dramaList[index];
    }
    return null;
  }

  dispose() {
    _dramaList.clear();
  }

  Future<void> loadDramaList() async {
    final res = await Request.rpc(GET_DRAMA_LIST, {'p_drama_id': dramaId});
    if (res is List) {
      _dramaList.clear();
      for (var item in res) {
        _dramaList.add(DramaItem(VideoMeta.fromJson(item)));
      }
    }
  }

  Future<UnlockQuote> getUnlockQuote() async {
    final res = await Request.rpc(GET_UNLOCK_QUOTE, {'p_drama_id': dramaId});
    return UnlockQuote.fromJson(res as Map<String, dynamic>);
  }

  // Spends coins on the server. Throws when the wallet is short; check with
  // Request.isInsufficientCoins(error).
  Future<void> unlockDrama(List<String> vidList, {int? expectedMaxCost}) async {
    account.requireRegistered();
    final owner = account.userId;
    final res = await Request.rpc(
        expectedMaxCost == null ? UNLOCK_EPISODES : 'unlock_episodes_checked', {
      'p_drama_id': dramaId,
      'p_episode_ids': vidList,
      if (expectedMaxCost != null) 'p_max_cost': expectedMaxCost
    });
    if (owner != account.userId) throw StateError('Account changed');
    if (res is Map<String, dynamic> && res['coins'] is int) {
      account.setCoins(res['coins'] as int);
    }
    await loadDramaList();
  }
}
