import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

class PlayerController {
  PlayerController({this.canPlay});

  final bool Function()? canPlay;
  final List<DramaItem> videoList = [];

  // 存储一份数据的冗余，方便快速查找，直接查找VideoController, 开销会比较大
  final Map<String, DramaItem> videoMetaMap = {};
  // videoController 列表
  final Map<String, VideoController> videoControllers = {};
  // 视频总数
  get videoCount => videoList.length;
  // vip视频meta列表
  get vipVideos =>
      videoList.where((video) => video.videoMeta.vip == true).toList();
  // 当前播放视频的索引
  String? _curVideoVid;
  int _focusRevision = 0;

  VideoController? getCurrentVideoController() {
    if (_curVideoVid == null) {
      return null;
    }
    return getVideoControllerByVid(_curVideoVid!);
  }

  pauseCurrentVideo() {
    final controller = getCurrentVideoController();
    if (controller != null) {
      controller.pause();
    }
  }

  void pauseAll() {
    for (final controller in videoControllers.values) {
      controller.pause();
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
      videoMetaMap[videoMeta.vid!] = video;
      videoControllers[videoMeta.vid!] = VideoController(
          videoMeta: videoMeta,
          dramaMeta: video.dramaMeta,
          canPlay: () =>
              _curVideoVid == videoMeta.vid && (canPlay?.call() ?? true),
          refreshVideo: () async {
            final owner = account.userId;
            final rows = await Request.rpc(
                GET_DRAMA_LIST, {'p_drama_id': video.dramaMeta?.dramaId});
            if (owner != account.userId) throw StateError('Account changed');
            final row = (rows as List)
                .cast<Map<String, dynamic>>()
                .where((row) => row['vid'] == videoMeta.vid)
                .firstOrNull;
            if (row == null) throw StateError('Episode is unavailable');
            return VideoMeta.fromJson(row);
          },
          source: videoMeta.vip == false ? videoMeta.playUrl : null);
    }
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

  // Keeps native players only around the visible page: buffers the next one
  // after the current one is ready and frees the ones further away.
  void focusOn(int index, {int keep = 1}) {
    for (var i = 0; i < videoList.length; i++) {
      final controller = getVideoControllerByIndex(i);
      if (controller == null) {
        continue;
      }
      if ((i - index).abs() > keep) {
        controller.release();
      }
    }
    final revision = ++_focusRevision;
    final current = index >= 0 && index < videoList.length
        ? getVideoControllerByIndex(index)
        : null;
    (current?.init() ?? Future<void>.value()).whenComplete(() {
      if (revision != _focusRevision || index + 1 >= videoList.length) return;
      getVideoControllerByIndex(index + 1)?.init();
    });
  }

  void releaseAllExcept(VideoController? keep) {
    _focusRevision++;
    for (final controller in videoControllers.values) {
      if (controller != keep) {
        controller.release();
      }
    }
  }

  void clearVideos() {
    _focusRevision++;
    _curVideoVid = null;
    videoList.clear();
    videoMetaMap.clear();
    for (var v in videoControllers.values) {
      v.dispose();
    }
    videoControllers.clear();
  }

  void dispose() {
    pauseAll();
    clearVideos();
  }
}
