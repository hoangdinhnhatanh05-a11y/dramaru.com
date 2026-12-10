import 'dart:async';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/playback_settings_service.dart';
import 'package:phim_ngan_ai/src/widgets/cover_image.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/widgets/episode_report.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/season_switcher.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/language_setting.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/speed_setting.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/series_modal.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/player_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/widgets/favorite_button.dart';
import 'package:phim_ngan_ai/src/widgets/vip_only_notice.dart';
import 'package:phim_ngan_ai/src/widgets/coin_unlock_notice.dart';
import 'package:phim_ngan_ai/src/widgets/drama_finished.dart';
import 'package:phim_ngan_ai/src/service/related_drama_service.dart';

class VerticalPlayer extends StatefulWidget {
  const VerticalPlayer({
    super.key,
    required this.playerController,
    required this.dramaService,
    required this.defaultOrder,
    required this.dramaMeta,
    required this.doUnlock,
    required this.unlockEpisode,
    required this.openVip,
    required this.onFinished,
    required this.onPlaybackResumed,
    this.currentTime = 0,
    this.seasons = const [],
    this.onOpenDrama,
    this.onAutoAdvanceLocked,
  });

  final PlayerController playerController;

  final DramaService dramaService;

  final int defaultOrder;
  final double currentTime;

  final Future<void> Function([int? order]) doUnlock;
  final Future<void> Function(int order, UnlockQuote quote) unlockEpisode;
  final Future<void> Function() openVip;

  final DramaMeta dramaMeta;

  // all seasons of the franchise; empty for a drama with one season
  final List<DramaMeta> seasons;
  final ValueChanged<DramaMeta>? onOpenDrama;
  final ValueChanged<int>? onAutoAdvanceLocked;
  final VoidCallback onFinished;
  final VoidCallback onPlaybackResumed;

  @override
  State<VerticalPlayer> createState() => _VerticalPlayerState();
}

class _VerticalPlayerState extends State<VerticalPlayer> {
  late PageController _pageController;

  int curOrder = 1;

  // The last episode finished; retain this state across background/resume.
  bool _seasonEnded = false;
  bool _replaying = false;
  int? _autoAdvancingToOrder;

  DramaMeta? get _nextSeason => nextSeasonOf(widget.seasons, widget.dramaMeta);

  @override
  void initState() {
    super.initState();
    for (var item in widget.dramaService.dramaList) {
      item.setDramaMeta(widget.dramaMeta);
    }
    curOrder = widget.defaultOrder;
    widget.playerController.addVideos(widget.dramaService.dramaList);
    widget.playerController.setCurVideoVidByIndex(widget.defaultOrder - 1);
    // Set the target before initializing the native player, even on a slow connection.
    widget.playerController
        .getCurrentVideoController()
        ?.setStartTimeMs(widget.currentTime * 1000);

    _pageController = PageController(initialPage: widget.defaultOrder - 1);

    // play episodes back to back like DramaBox: at the end of an episode
    // swipe to the next one (or replay when configured); after the last
    // episode of a season offer the next season
    final count = widget.dramaService.dramaList.length;
    for (var i = 0; i < count; i++) {
      final controller = widget.playerController.getVideoControllerByIndex(i)!;
      controller.setLooping(playbackSettings.replayOnEnd);
      controller.onCompleted = () {
        if (!mounted || i != curOrder - 1) {
          return;
        }
        if (playbackSettings.replayOnEnd) {
          unawaited(
              controller.seekTo(Duration.zero).then((_) => controller.play()));
          return;
        }
        if (i + 1 < count) {
          _autoAdvancingToOrder = i + 2;
          _pageController.nextPage(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut);
        } else {
          controller.pause();
          widget.onFinished();
          setState(() => _seasonEnded = true);
        }
      };
    }

    playbackSettings.addListener(_syncLooping);

    Future.microtask(() {
      if (!mounted) return;
      final curVideoController =
          widget.playerController.getCurrentVideoController();
      curVideoController?.play();
      widget.playerController.focusOn(curOrder - 1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _precacheCovers(curOrder, curOrder + 1);
    });
  }

  void _syncLooping() {
    final count = widget.dramaService.dramaList.length;
    for (var i = 0; i < count; i++) {
      final controller = widget.playerController.getVideoControllerByIndex(i);
      if (controller != null) {
        unawaited(controller.setLooping(playbackSettings.replayOnEnd));
      }
    }
  }

  Future<void> _replay() async {
    if (_replaying) return;
    _replaying = true;
    try {
      final first = widget.playerController.getVideoControllerByIndex(0)!;
      await first.seekToTimeMs(0);
      if (!mounted) return;
      widget.onPlaybackResumed();
      setState(() => _seasonEnded = false);
      if (curOrder == 1) {
        first.play();
      } else {
        _pageController.jumpToPage(0);
      }
    } finally {
      _replaying = false;
    }
  }

  Future<void> showSeriesSelect() async {
    final result = await showModalBottomSheet(
        context: context,
        backgroundColor: Colors.black,
        builder: (builder) {
          return SeriesModal(
            currentIndex: curOrder - 1,
            dramaMeta: widget.dramaMeta,
            dramaService: widget.dramaService,
            mode: 1,
          );
        });
    if (result != null) {
      if (result['action'] == SeriesModalAction.switchSeries) {
        final index = result['index'];
        _pageController.jumpToPage(index);
        return;
      }

      if (result['action'] == SeriesModalAction.lockAllSeries) {
        widget.doUnlock();
        return;
      }
    }
  }

  @override
  dispose() {
    playbackSettings.removeListener(_syncLooping);
    _pageController.dispose();
    super.dispose();
  }

  late double paddingBottom = 0;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.of(context).padding;
    if (paddingBottom == 0) {
      paddingBottom = padding.bottom;
    }
    // dubbed or multi-subtitle episodes: a «Язык» button between the episode
    // list and the speed (subtitles also have a CC button on the video that
    // opens the same sheet)
    final current = widget.playerController.getCurrentVideoController();
    final hasLanguages = current != null &&
        (current.audioTracks.length > 1 || current.subtitleTracks.length > 1);
    return Stack(children: [
      Column(
        children: [
          Expanded(
            child: PageView.builder(
              scrollDirection: Axis.vertical,
              allowImplicitScrolling: true,
              controller: _pageController,
              itemCount: widget.dramaService.dramaList.length,
              onPageChanged: _pageChange,
              itemBuilder: (context, index) {
                final videoController =
                    widget.playerController.getVideoControllerByIndex(index);
                final currentVideoController =
                    widget.playerController.getCurrentVideoController();
                if (currentVideoController == null) {
                  widget.playerController.setCurVideoVidByIndex(index);
                }
                if (videoController!.isVip) {
                  return Stack(fit: StackFit.expand, children: [
                    CoverImage(videoController.videoMeta.coverUrl),
                    // reader mode: a notice instead of the unlock dialog
                    if (readerMode)
                      VipOnlyNotice(
                          onSignedIn: () => widget.doUnlock(index + 1))
                    else
                      CoinUnlockNotice(
                          key: ValueKey(
                              '${widget.dramaMeta.dramaId}:${index + 1}'),
                          order: index + 1,
                          needsSignIn: !account.isRegistered,
                          loadQuote: widget.dramaService.getUnlockQuote,
                          onSignIn: () => widget.doUnlock(index + 1),
                          onUnlock: (quote) =>
                              widget.unlockEpisode(index + 1, quote),
                          onVip: widget.openVip),
                  ]);
                }

                return VerticalVideoPage(
                    videoController: videoController,
                    showLeading: false,
                    showRecommend: false,
                    showLeadingAvatar: false,
                    showPausedInfo: true);
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.only(bottom: paddingBottom),
            child: SizedBox(
              height: 48.w,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16.0, 12, 16, 0).w,
                child: Row(
                  children: [
                    GestureDetector(
                      key: const Key('episode-list-button'),
                      onTap: () {
                        showSeriesSelect();
                      },
                      child: Container(
                        width: hasLanguages ? 215.w : 289.w,
                        height: 32.w,
                        padding: const EdgeInsets.symmetric(
                                vertical: 8, horizontal: 16)
                            .w,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(15.w),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Image.asset(
                              'assets/minidrama/common/series_icon.png',
                              width: 20.w,
                              height: 20.w,
                            ),
                            SizedBox(width: 4.w),
                            Expanded(
                                child: Text(
                              context.l10n.episodeListWithTotal(
                                  widget.dramaService.dramaList.length),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14,
                                  height: 16 / 14,
                                  color: Colors.white),
                            )),
                            Padding(
                              padding: const EdgeInsets.only(top: 4.0).w,
                              child: Transform.rotate(
                                angle: 0.5 * pi,
                                child: const Icon(
                                  Icons.arrow_back_ios,
                                  color: Colors.white,
                                  size: 16,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (hasLanguages)
                      Expanded(
                        child: GestureDetector(
                          key: const Key('language-button'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _changeLanguage(context, current),
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.translate,
                                    color: Colors.white, size: 16),
                                const SizedBox(width: 4),
                                Text(context.l10n.mediaLanguageShort,
                                    style:
                                        const TextStyle(color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (widget.playerController.getCurrentVideoController() !=
                        null)
                      Expanded(
                          child: ListenableBuilder(
                        builder: (context, child) {
                          final videoController = widget.playerController
                              .getCurrentVideoController();
                          return GestureDetector(
                            onTap: () => _changeSpeed(context, videoController),
                            child: Center(
                              child: Text(
                                  context.l10n.playbackSpeedValue(
                                      videoController!.speed.speed),
                                  style: const TextStyle(color: Colors.white)),
                            ),
                          );
                        },
                        listenable: widget.playerController
                            .getCurrentVideoController()!,
                      ))
                  ],
                ),
              ),
            ),
          )
        ],
      ),
      Positioned(
          top: padding.top + 5.w,
          left: 24.w,
          child: GestureDetector(
            key: const Key('player-back'),
            onTap: () {
              widget.playerController.getCurrentVideoController()?.pause();
              Navigator.pop(context);
            },
            child: Row(
              children: [
                const Icon(
                  Icons.arrow_back_ios,
                  color: Colors.white,
                ),
                Text(
                  context.l10n.episodeNumber(curOrder),
                  style: const TextStyle(
                      fontSize: 18,
                      height: 26 / 18,
                      fontWeight: FontWeight.w500,
                      color: Color.fromRGBO(255, 255, 255, 1)),
                )
              ],
            ),
          )),
      Positioned(
          top: padding.top + 5.w,
          right: 16.w,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            FavoriteButton(dramaId: widget.dramaMeta.dramaId!),
            const SizedBox(width: 8),
            if (widget.playerController.getCurrentVideoController()
                case final controller?)
              EpisodeReportButton(videoController: controller),
          ])),
      if (widget.seasons.isNotEmpty && widget.onOpenDrama != null)
        Positioned(
          top: padding.top + 44.w,
          left: 16.w,
          right: 16.w,
          child: SeasonSwitcher(
            seasons: widget.seasons,
            current: widget.dramaMeta,
            onSelected: widget.onOpenDrama!,
          ),
        ),
      if (_seasonEnded && _nextSeason != null)
        Positioned.fill(
          child: NextSeasonOffer(
            seasons: widget.seasons,
            current: widget.dramaMeta,
            onNext: () => widget.onOpenDrama?.call(_nextSeason!),
          ),
        ),
      if (_seasonEnded && _nextSeason == null)
        Positioned.fill(
          child: DramaFinishedPanel(
            drama: widget.dramaMeta,
            loadRecommendations: () =>
                loadRelatedDramas(widget.dramaMeta.dramaId!),
            onSelected: (drama) => widget.onOpenDrama?.call(drama),
            onReplay: _replay,
            onClose: () => Navigator.pop(context),
          ),
        ),
    ]);
  }

  _changeSpeed(BuildContext context, VideoController videoController) async {
    return showModalBottomSheet<int>(
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
      ),
      context: context,
      scrollControlDisabledMaxHeightRatio: 0.4,
      builder: (BuildContext context) {
        return SpeedSetting(videoController: videoController);
      },
    );
  }

  Future<void> _changeLanguage(
      BuildContext context, VideoController videoController) {
    return showLanguageSheet(context, videoController);
  }

  _pageChange(int index) {
    final autoAdvanced = _autoAdvancingToOrder == index + 1;
    _autoAdvancingToOrder = null;
    widget.onPlaybackResumed();
    setState(() {
      curOrder = index + 1;
      _seasonEnded = false;
    });
    widget.playerController.pauseCurrentVideo();
    widget.playerController.setCurVideoVidByIndex(index);
    widget.playerController.getCurrentVideoController()?.play();
    widget.playerController.focusOn(index);
    _precacheCovers(index + 1, index + 2);
    if (autoAdvanced) {
      final target = widget.playerController.getVideoControllerByIndex(index);
      if (target != null && target.isVip && !readerMode) {
        widget.onAutoAdvanceLocked?.call(index + 1);
      }
    }
  }

  void _precacheCovers(int from, int to) {
    if (!mounted) return;
    final count = widget.playerController.videoCount;
    for (var i = from; i <= to && i < count; i++) {
      final url = widget.playerController
          .getVideoControllerByIndex(i)
          ?.videoMeta
          .coverUrl;
      CoverImage.precache(context, url);
    }
  }
}
