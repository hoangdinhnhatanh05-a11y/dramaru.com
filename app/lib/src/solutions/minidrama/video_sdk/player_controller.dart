import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

class _Loan {
  _Loan({
    required this.canPlay,
    required this.onCompleted,
    required this.looping,
    required this.speed,
    required this.onFeedOpen,
    required this.onFeedFirstCompleted,
  });

  final bool Function()? canPlay;
  final VoidCallback? onCompleted;
  final bool looping;
  final PlaySpeed speed;
  final VoidCallback? onFeedOpen;
  final VoidCallback? onFeedFirstCompleted;
}

class PlayerController implements VideoOwner {
  PlayerController({this.canPlay, this.onReturned});

  final bool Function()? canPlay;
  final void Function(VideoController)? onReturned;
  final List<DramaItem> videoList = [];

  // 存储一份数据的冗余，方便快速查找，直接查找VideoController, 开销会比较大
  final Map<String, DramaItem> videoMetaMap = {};
  // videoController 列表
  final Map<String, VideoController> videoControllers = {};
  final Map<VideoController, _Loan> _loans = {};
  final Map<String, VideoController> _adopted = {};
  // 视频总数
  get videoCount => videoList.length;
  // vip视频meta列表
  get vipVideos =>
      videoList.where((video) => video.videoMeta.vip == true).toList();
  // 当前播放视频的索引
  String? _curVideoVid;
  int _focusRevision = 0;
  Timer? _standbyTimer;

  VideoController? getCurrentVideoController() {
    if (_curVideoVid == null) {
      return null;
    }
    return getVideoControllerByVid(_curVideoVid!);
  }

  pauseCurrentVideo() {
    final controller = getCurrentVideoController();
    if (controller != null && !_loans.containsKey(controller)) {
      controller.pause();
    }
  }

  void pauseAll() {
    for (final controller in videoControllers.values) {
      if (!_loans.containsKey(controller)) {
        controller.pause();
      }
    }
  }

  // 设置当前播放的视频
  void setCurVideoVidByIndex(int index) {
    final videoMeta = videoList[index].videoMeta;
    if (_curVideoVid != videoMeta.vid) pauseAll();
    _curVideoVid = videoMeta.vid;
  }

  // 根据索引查找VideoController
  VideoController? getVideoControllerByIndex(int index) {
    return videoControllers[videoList[index].videoMeta.vid!];
  }

  // 根据vid查找VideoController
  VideoController? getVideoControllerByVid(String vid) {
    return videoControllers[vid];
  }

  // 添加视频
  void addVideos(List<DramaItem> videos) {
    final uniqVideos = videos
        .where((video) => !videoControllers.containsKey(video.videoMeta.vid));
    videoList.addAll(uniqVideos);
    for (var video in uniqVideos) {
      final videoMeta = video.videoMeta;
      final vid = videoMeta.vid!;
      videoMetaMap[vid] = video;
      final borrowed = _adopted[vid];
      if (borrowed != null) {
        borrowed.canPlay =
            () => _curVideoVid == vid && (canPlay?.call() ?? true);
        videoControllers[vid] = borrowed;
      } else {
        final controller = VideoController(
            videoMeta: videoMeta,
            dramaMeta: video.dramaMeta,
            canPlay: () => _curVideoVid == vid && (canPlay?.call() ?? true),
            refreshVideo: () async {
              final owner = account.userId;
              final dramaId = video.dramaMeta?.dramaId;
              if (dramaId != null && vid.isNotEmpty) {
                try {
                  final res = await Request.rpc('refresh_episode_play_url', {
                    'p_drama_id': dramaId,
                    'p_episode_id': vid,
                  });
                  if (owner != account.userId) {
                    throw StateError('Account changed');
                  }
                  if (res is Map<String, dynamic>) {
                    return VideoMeta.fromJson(res);
                  }
                } catch (_) {
                  if (owner != account.userId) rethrow;
                  // Server may not support refresh_episode_play_url yet; fall back.
                }
              }
              final rows =
                  await Request.rpc(GET_DRAMA_LIST, {'p_drama_id': dramaId});
              if (owner != account.userId) {
                throw StateError('Account changed');
              }
              final row = (rows as List)
                  .cast<Map<String, dynamic>>()
                  .where((row) => row['vid'] == videoMeta.vid)
                  .firstOrNull;
              if (row == null) throw StateError('Episode is unavailable');
              return VideoMeta.fromJson(row);
            },
            source: videoMeta.vip == false ? videoMeta.playUrl : null);
        controller.owner = this;
        videoControllers[vid] = controller;
      }
    }
  }

  bool lend(VideoController c) {
    if (c.owner != this ||
        videoControllers[c.videoMeta.vid] != c ||
        _loans.containsKey(c) ||
        !c.canHandOff) {
      return false;
    }
    _loans[c] = _Loan(
      canPlay: c.canPlay,
      onCompleted: c.onCompleted,
      looping: c.looping,
      speed: c.speed,
      onFeedOpen: c.onFeedOpen,
      onFeedFirstCompleted: c.onFeedFirstCompleted,
    );
    c.onFeedOpen = null;
    c.onFeedFirstCompleted = null;
    return true;
  }

  void adopt(VideoController c) {
    _adopted[c.videoMeta.vid!] = c;
  }

  @override
  void takeBack(VideoController c) {
    final loan = _loans.remove(c);
    if (loan == null || videoControllers[c.videoMeta.vid] != c) {
      c.dispose();
      return;
    }
    c.canPlay = loan.canPlay;
    c.onCompleted = loan.onCompleted;
    c.setLooping(loan.looping);
    c.setPlaybackSpeed(loan.speed);
    c.onFeedOpen = loan.onFeedOpen;
    c.onFeedFirstCompleted = loan.onFeedFirstCompleted;
    onReturned?.call(c);
  }

  // 如果视频列表中有vip视频，解锁后，更新vip视频列表
  void updateVideo(List<DramaItem> videos) {
    for (var video in videos) {
      final vid = video.videoMeta.vid; // 视频的vid
      videoMetaMap[vid!] = video;
      final videoMeta = video.videoMeta;
      final controller = videoControllers[vid];
      if (controller != null && controller.isVip && videoMeta.vip == false) {
        controller.videoMeta = videoMeta;
        controller.source = videoMeta.playUrl;
      }
    }
  }

  // Keeps native players only around the visible page: frees far decoders
  // first, buffers the current episode, then after a short debounce warms the
  // next and previous neighbors for instant swipes.
  void focusOn(int index, {int keep = 1}) {
    final rev = ++_focusRevision;
    _standbyTimer?.cancel();
    _standbyTimer = null;
    unawaited(_focusAsync(index, keep, rev));
  }

  Future<void> _focusAsync(int index, int keep, int rev) async {
    final evictions = <Future<void>>[];
    for (var i = 0; i < videoList.length; i++) {
      final controller = getVideoControllerByIndex(i);
      if (controller == null || _loans.containsKey(controller)) {
        continue;
      }
      if ((i - index).abs() > keep) {
        evictions.add(controller.release());
      }
    }
    if (evictions.isNotEmpty) {
      await Future.wait(evictions);
      if (rev != _focusRevision) return;
    }
    final current = index >= 0 && index < videoList.length
        ? getVideoControllerByIndex(index)
        : null;
    if (current != null && !_loans.containsKey(current)) {
      await current.init();
      if (rev != _focusRevision) return;
    }
    _standbyTimer?.cancel();
    _standbyTimer = Timer(const Duration(milliseconds: 120), () {
      _standbyTimer = null;
      if (rev != _focusRevision) return;
      unawaited(_preloadNeighbors(index, rev));
    });
  }

  Future<void> _preloadNeighbors(int index, int rev) async {
    if (index + 1 < videoList.length) {
      final next = getVideoControllerByIndex(index + 1);
      if (next != null && !_loans.containsKey(next)) {
        await next.init();
        if (rev != _focusRevision) return;
      }
    }
    if (index - 1 >= 0 && index - 1 < videoList.length) {
      final prev = getVideoControllerByIndex(index - 1);
      if (prev != null && !_loans.containsKey(prev) && !prev.didVideoReady) {
        await prev.init();
      }
    }
  }

  void releaseAllExcept(VideoController? keep) {
    _focusRevision++;
    _standbyTimer?.cancel();
    _standbyTimer = null;
    for (final controller in videoControllers.values) {
      if (controller != keep && !_loans.containsKey(controller)) {
        controller.release();
      }
    }
  }

  void clearVideos() {
    _focusRevision++;
    _standbyTimer?.cancel();
    _standbyTimer = null;
    _curVideoVid = null;
    videoList.clear();
    videoMetaMap.clear();
    final handled = <VideoController>{};
    final adopted = _adopted.values.toList();
    _adopted.clear();
    final controllers = videoControllers.values.toList();
    videoControllers.clear();

    void returnOrDispose(VideoController c) {
      if (!handled.add(c)) return;
      if (_loans.containsKey(c)) {
        return;
      }
      final o = c.owner;
      if (o != null && o != this) {
        c.onCompleted = null;
        c.pause();
        o.takeBack(c);
      } else {
        c.dispose();
      }
    }

    for (final c in adopted) {
      returnOrDispose(c);
    }
    for (final c in controllers) {
      returnOrDispose(c);
    }
  }

  void dispose() {
    pauseAll();
    clearVideos();
  }
}
