import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/widgets/cover_image.dart';
import 'package:phim_ngan_ai/src/widgets/episode_report.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/avatar.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:lottie/lottie.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/drama_leading.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/recommend_bar.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/language_setting.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/video_control.dart';
import 'package:phim_ngan_ai/src/widgets/age_badge.dart';
import 'package:phim_ngan_ai/src/widgets/paused_drama_info.dart';

enum AnimType {
  like,
  unlike,
}

class VerticalVideoPage extends StatefulWidget {
  const VerticalVideoPage(
      {super.key,
      required this.videoController,
      this.showLeading = true,
      this.showRecommend = true,
      this.showLeadingAvatar = true,
      this.showPausedInfo = false,
      this.onNotInterested});
  final VideoController videoController;

  // the player: while paused, the title and synopsis
  final bool showPausedInfo;

  final bool showLeading;
  final bool showRecommend;
  final bool showLeadingAvatar;
  final VoidCallback? onNotInterested;

  @override
  State<VerticalVideoPage> createState() => _VerticalVideoPageState();
}

class _VerticalVideoPageState extends State<VerticalVideoPage>
    with TickerProviderStateMixin {
  AnimType? _animType;

  @override
  void initState() {
    super.initState();
    widget.videoController.likeCount ??=
        widget.videoController.videoMeta.like ?? 0;
  }

  Future<void> _like() async {
    final controller = widget.videoController;
    setState(() {
      _animType = controller.likedLocally ? AnimType.like : AnimType.unlike;
    });
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    setState(() {
      _animType = null;
      controller.likedLocally = !controller.likedLocally;
      final current = controller.likeCount ?? controller.videoMeta.like ?? 0;
      controller.likeCount =
          controller.likedLocally ? current + 1 : current - 1;
    });
  }

  // Wide videos keep their full frame inside the portrait player.
  Widget _horizontalVideo(BuildContext context) {
    final videoController = widget.videoController;
    return Center(
      child: AspectRatio(
        aspectRatio: videoController.aspectRatio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            videoController.getPlayView(),
            if (!videoController.didRenderFrame)
              CoverImage(videoController.videoMeta.coverUrl,
                  fit: BoxFit.contain),
            GestureDetector(
              onTap: () {
                if (videoController.getPlayStatus() == PlaybackState.playing) {
                  videoController.pause();
                } else {
                  videoController.play();
                }
              },
              child: Container(color: Colors.transparent),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final videoMeta = widget.videoController.videoMeta;
    final videoController = widget.videoController;
    return ListenableBuilder(
      listenable: widget.videoController,
      builder: (context, child) {
        final loadStatus = videoController.getLoadStatus();
        final pausedInfo = widget.showPausedInfo &&
            videoController.dramaMeta != null &&
            videoController.didVideoReady &&
            videoController.didStartToPlay &&
            videoController.getPlayStatus() == PlaybackState.paused;
        return Stack(children: [
          !videoController.isVertical
              ? _horizontalVideo(context)
              : _verticalVideo(videoController),
          // 加载中
          if (videoController.didStartToPlay &&
              (loadStatus == null || loadStatus == LoadState.stalled))
            const Center(child: CircularProgressIndicator()),
          GestureDetector(
            onTap: () => {
              if (videoController.getPlayStatus() == PlaybackState.playing)
                {videoController.pause()}
              else
                {videoController.play()}
            },
            child: VideoControl(videoController: videoController),
          ),
          if (videoController.getPlayStatus() == PlaybackState.error)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(context.l10n.videoPlaybackFailed,
                    style: const TextStyle(color: Colors.white, fontSize: 15)),
                SizedBox(height: 10.w),
                OutlinedButton(
                  onPressed: videoController.retry,
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54)),
                  child: Text(context.l10n.retry),
                ),
              ]),
            ),
          // "16+" in the corner for the first seconds of the episode, below
          // the player's favorite button and season switcher
          Positioned(
            top: MediaQuery.of(context).padding.top + 92.w,
            right: 16.w,
            child: PlayerAgeMark(videoController: videoController),
          ),
          if (widget.showLeading)
            DramaLeading(videoController: videoController),
          if (widget.showRecommend)
            RecommendBar(
              videoController: videoController,
            ),
          // above the progress bar, which stays usable
          if (pausedInfo)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16.w,
              child: PausedDramaInfo(
                dramaMeta: videoController.dramaMeta!,
                episode: videoMeta.order ?? 1,
                onResume: videoController.play,
              ),
            ),
          if (widget.showLeading)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              right: 12,
              child: EpisodeReportButton(videoController: videoController),
            ),
          // the icons stay 28.w from the edge; counters like "12,3 тыс." get
          // the whole width and shrink rather than wrap
          if (!pausedInfo)
            Positioned(
                right: 0,
                bottom: 54.w,
                child: SizedBox(
                    height: (videoController.hasSubtitles ? 270.w : 200.w) +
                        (widget.onNotInterested != null ? 60.w : 0),
                    width: 56.w,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (widget.onNotInterested != null)
                          IconButton(
                            key: const Key('feed-not-interested'),
                            tooltip: context.l10n.feedNotInterested,
                            padding: EdgeInsets.zero,
                            constraints: BoxConstraints.tightFor(
                                width: 44.w, height: 44.w),
                            icon: Icon(Icons.not_interested,
                                color: Colors.white, size: 40.w),
                            onPressed: widget.onNotInterested,
                          ),
                        if (widget.onNotInterested != null)
                          SizedBox(height: 14.w),
                        // Opens the audio/subtitles picker; subtitles are
                        // always on and cannot be turned off.
                        if (videoController.hasSubtitles)
                          SubtitlesButton(
                            size: 44.w,
                            fontSize: 12.w,
                            onTap: () =>
                                showLanguageSheet(context, videoController),
                          ),
                        if (videoController.hasSubtitles)
                          SizedBox(height: 14.w),
                        if (videoMeta.uid != null && widget.showLeadingAvatar)
                          DecoratedBox(
                              decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(22.w),
                                  border: Border.all(
                                      color: Colors.white, width: 2.w)),
                              child: Container(
                                padding: EdgeInsets.all(2.w),
                                child: ClipOval(
                                  child: Image.asset(
                                      getAvatarUrl(videoMeta.uid.toString()),
                                      height: 40.w,
                                      width: 40.w),
                                ),
                              )),
                        SizedBox(height: 16.w),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              child: Stack(children: [
                                if (_animType == null)
                                  GestureDetector(
                                    onTap: () {
                                      _like();
                                    },
                                    child: Image.asset(
                                      videoController.likedLocally
                                          ? 'assets/minidrama/common/like.png'
                                          : 'assets/minidrama/common/unlike.png',
                                      height: 44.w,
                                      width: 44.w,
                                    ),
                                  ),
                                if (_animType != null)
                                  Lottie.asset(
                                    _animType == AnimType.unlike
                                        ? 'assets/minidrama/lotties/like_icondata.json'
                                        : 'assets/minidrama/lotties/like_cancel.json',
                                    height: 44.w,
                                    width: 44.w,
                                  )
                              ]),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                context.l10n.compactCount(
                                    videoController.likeCount ??
                                        videoMeta.like ??
                                        0),
                                maxLines: 1,
                                style: TextStyle(
                                    fontSize: 14.w,
                                    height: 20 / 14,
                                    color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      ],
                    )))
        ]);
      },
    );
  }

  _verticalVideo(VideoController videoController) {
    return Stack(children: [
      videoController.getPlayView(),
      if (!videoController.didRenderFrame)
        SizedBox.expand(
          child: CoverImage(videoController.videoMeta.coverUrl),
        )
    ]);
  }
}
