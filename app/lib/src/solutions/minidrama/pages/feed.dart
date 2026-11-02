import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/consent_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/feed_signal_service.dart';
import 'package:phim_ngan_ai/src/service/feed_progress_policy.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/feed_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/player_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:logger/logger.dart';

final Logger _logger = Logger();

// ignore: must_be_immutable
class FeedView extends StatefulWidget {
  FeedView({super.key, required this.active});

  bool active;

  static const routeName = '/feed';

  @override
  State<FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends State<FeedView> with WidgetsBindingObserver {
  late FeedService _feedService;

  LoadStatus _loadStatus = LoadStatus.LOADING;

  late bool _loadingMore = false;

  final PageController _pageController = PageController();

  final PlayerController _playerController = PlayerController();
  bool _networkInterrupt = false;
  late final FeedSignalBuffer _signals = FeedSignalBuffer(
      send: (events) async {
        await Request.rpc('record_feed_signals', {'p_events': events})
            .timeout(const Duration(seconds: 10));
      },
      owner: () => account.userId,
      enabled: () => consent.recommendationsEnabled.value);
  FeedExposure? _exposure;
  VideoController? _tracked;
  String? _trackedOwner;
  Duration _lastPlayed = Duration.zero;
  Timer? _exposureTimer;
  final Stopwatch _visibleClock = Stopwatch()..start();
  Duration _lastTick = Duration.zero;
  bool _foreground = true;
  FeedProgressPolicy _progressPolicy = FeedProgressPolicy();
  Duration _progressStartedAt = Duration.zero;
  int _requestRevision = 0;

  void _track(VideoController controller, {bool swiped = false}) {
    if (_tracked == controller && _trackedOwner == account.userId) return;
    _tickExposure();
    _saveFeedProgress(force: true);
    _exposure?.leave(swiped: swiped);
    _tracked?.onFeedOpen = null;
    _tracked?.onFeedFirstCompleted = null;
    _tracked = controller;
    _trackedOwner = account.userId;
    _lastPlayed = controller.playedTime;
    _progressPolicy = FeedProgressPolicy();
    _progressStartedAt = controller.playedTime;
    _lastTick = _visibleClock.elapsed;
    final owner = _trackedOwner;
    _exposure = FeedExposure(controller.dramaMeta!.dramaId!, (id, kind) {
      if (owner == account.userId) _signals.add(id, kind);
    });
    controller.onFeedOpen = () {
      _progressPolicy.open();
      _exposure?.open();
      _saveFeedProgress(force: true);
      unawaited(_signals.flush());
    };
    controller.onFeedFirstCompleted = () {
      _progressPolicy.open();
      _exposure?.open();
      _saveFeedProgress(force: true);
    };
  }

  void _tickExposure() {
    final current = _tracked;
    final now = _visibleClock.elapsed;
    final elapsed = now - _lastTick;
    _lastTick = now;
    if (current == null || _trackedOwner != account.userId) return;
    final delta = current.playedTime - _lastPlayed;
    _lastPlayed = current.playedTime;
    if (widget.active &&
        _foreground &&
        ModalRoute.of(context)?.isCurrent == true) {
      _exposure?.tick(
          elapsed > const Duration(milliseconds: 500)
              ? const Duration(milliseconds: 250)
              : elapsed,
          delta.isNegative ? Duration.zero : delta);
      _saveFeedProgress();
    }
  }

  void _saveFeedProgress({bool force = false}) {
    final current = _tracked;
    final owner = _trackedOwner;
    if (current == null ||
        owner == null ||
        owner != account.userId ||
        current.position <= Duration.zero) {
      return;
    }
    final target = _progressPolicy.next(
        played: current.playedTime - _progressStartedAt, force: force);
    final seconds = current.position.inSeconds;
    if (target == FeedProgressTarget.episodeView) {
      unawaited(Request.rpc('record_feed_view', {
        'p_drama_id': current.dramaMeta!.dramaId!,
        'p_position_seconds': seconds,
      }).catchError((_) => null));
    } else if (target == FeedProgressTarget.continueWatching) {
      unawaited(library
          .saveProgress(current.dramaMeta!.dramaId!, 1, seconds, owner: owner)
          .catchError((_) {}));
    }
  }

  void _onRecommendationsChanged() {
    if (!mounted) return;
    _saveFeedProgress(force: true);
    if (!consent.recommendationsEnabled.value) _signals.clear();
    _exposure?.leave(swiped: false);
    _tracked = null;
    _feedService.dispose();
    _playerController.clearVideos();
    _loadingMore = false;
    setState(() => _loadStatus = LoadStatus.LOADING);
    _initFeedData();
  }

  AppLifecycleListener? _lifecycleListener;
  // the feed is disposed when the consent is withdrawn (the consent screen
  // replaces the tabs) and built again after a new consent
  StreamSubscription<List<ConnectivityResult>>? _connectivity;

  @override
  void didUpdateWidget(covariant FeedView oldWidget) {
    final currentPlaybackController =
        _playerController.getCurrentVideoController();
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      if (widget.active) {
        if (currentPlaybackController != null) {
          _track(currentPlaybackController);
        }
        currentPlaybackController?.play();
      } else {
        _saveFeedProgress(force: true);
        currentPlaybackController?.pause();
      }
    }
  }

  @override
  void initState() {
    super.initState();

    initAppLifecycleListener();
    consent.recommendationChanges.addListener(_onRecommendationsChanged);
    _exposureTimer = Timer.periodic(
        const Duration(milliseconds: 250), (_) => _tickExposure());

    WakelockPlus.enable();
    WidgetsBinding.instance.addObserver(this);
    _feedService = FeedService();
    _initFeedData();
    _connectivity = Connectivity()
        .onConnectivityChanged
        .listen((List<ConnectivityResult> result) {
      if (!mounted) {
        return;
      }
      if (result.contains(ConnectivityResult.none)) {
        Fluttertoast.showToast(
          msg: context.l10n.networkLost,
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
        );
        _logger.i('[feed page]: network interrupt');
      } else {
        if (_networkInterrupt && mounted) {
          Fluttertoast.showToast(
            msg: context.l10n.networkRestored,
            toastLength: Toast.LENGTH_SHORT,
            gravity: ToastGravity.BOTTOM,
          );
        }
        _networkInterrupt = false;
      }
      setState(() {});
    });
  }

  initAppLifecycleListener() {
    _lifecycleListener = AppLifecycleListener(onResume: () {
      changePlayerState(false);
    }, onInactive: () {
      changePlayerState(true);
    }, onHide: () {
      changePlayerState(true);
    }, onShow: () {
      changePlayerState(false);
    }, onDetach: () {
      changePlayerState(true);
    });
  }

  changePlayerState(isNeedPause) {
    if (!mounted) {
      return;
    }
    final currentPlaybackController =
        _playerController.getCurrentVideoController();
    _foreground = !isNeedPause;
    if (isNeedPause) {
      _saveFeedProgress(force: true);
      unawaited(_signals.flush());
      currentPlaybackController?.pause();
    } else {
      if (widget.active && ModalRoute.of(context)?.isCurrent == true) {
        currentPlaybackController?.play();
      } else {
        currentPlaybackController?.pause();
      }
    }
  }

  @override
  void dispose() {
    _saveFeedProgress(force: true);
    _exposure?.leave(swiped: false);
    _exposureTimer?.cancel();
    consent.recommendationChanges.removeListener(_onRecommendationsChanged);
    unawaited(_signals.flush().whenComplete(_signals.dispose));
    super.dispose();
    _connectivity?.cancel();
    _lifecycleListener?.dispose();
    _feedService.dispose();
    _playerController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
  }

  _initFeedData() async {
    final revision = ++_requestRevision;
    await consent.flush();
    if (!mounted || revision != _requestRevision) return;
    final res = await _feedService.loadFeed();
    if (!mounted || revision != _requestRevision) {
      return;
    }
    if (res == RequestStatus.SUCCESS) {
      _loadStatus = LoadStatus.SUCCESS;
      _playerController.dispose();
      final feedList = _feedService.getFeedList();
      _playerController.addVideos(feedList);
    } else {
      if (_feedService.feedCount == 0) _loadStatus = LoadStatus.FAILED;
    }
    setState(() {});
  }

  Future<void> _handleRefresh() async {
    _saveFeedProgress(force: true);
    _requestRevision++;
    final failed = context.l10n.loadFailed;
    _exposure?.leave(swiped: false);
    _tracked = null;
    _feedService.dispose();
    final res = await _feedService.loadFeed();
    if (!mounted) {
      return;
    }
    if (res == RequestStatus.SUCCESS) {
      _playerController.dispose();
      final feedList = _feedService.getFeedList();
      _playerController.addVideos(feedList);
    } else {
      Fluttertoast.showToast(
        msg: failed,
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        timeInSecForIosWeb: 1,
        textColor: Colors.white,
        fontSize: 16.0,
      );
    }
    setState(() {});
  }

  scrollBottomHandler() async {
    if ((_pageController.page ?? 0).truncate() != _feedService.feedCount - 1 ||
        _feedService.feedCount <= 1) {
      return;
    }
    loadMore(showLoading: true);
  }

  loadMore({showLoading = false}) async {
    if (_loadingMore || !_feedService.hasMore) {
      return;
    }
    _loadingMore = true;
    final failed = context.l10n.loadFailed;
    if (showLoading) {
      setState(() {});
    }
    final res = await _feedService.loadFeed();
    if (!mounted) {
      return;
    }
    if (res == RequestStatus.SUCCESS) {
      _loadingMore = false;
      final feedList = _feedService.getFeedList();
      _playerController.addVideos(feedList);
    } else {
      Fluttertoast.showToast(
        msg: failed,
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.BOTTOM,
        timeInSecForIosWeb: 1,
        textColor: Colors.white,
        fontSize: 16.0,
      );
      _loadingMore = false;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    Widget? body;
    if (_loadStatus == LoadStatus.LOADING) {
      body = const Center(
        child: SizedBox(
          width: 50,
          height: 50,
          child: CircularProgressIndicator(
            color: Colors.white,
            strokeWidth: 2,
          ),
        ),
      );
    }
    if (_loadStatus == LoadStatus.FAILED) {
      body = Center(
        child: Text(context.l10n.loadFailed),
      );
    }

    if (body != null) {
      return body;
    }

    return OrientationBuilder(
      builder: (context, orientation) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is OverscrollNotification) {
                scrollBottomHandler();
              }
              return true;
            },
            child: RefreshIndicator.adaptive(
              onRefresh: _handleRefresh,
              child: Stack(children: [
                PageView.builder(
                    scrollDirection: Axis.vertical,
                    itemCount: _playerController.videoCount,
                    controller: _pageController,
                    onPageChanged: _pageChange,
                    itemBuilder: (context, idx) {
                      final controller =
                          _playerController.getVideoControllerByIndex(idx);
                      if (idx == 0 &&
                          controller!.didStartToPlay == false &&
                          widget.active) {
                        _playerController.setCurVideoVidByIndex(idx);
                        _track(controller);
                        controller.play();
                      } else {
                        controller!.init();
                      }
                      return VerticalVideoPage(videoController: controller);
                    }),
                Positioned(
                    top: MediaQuery.paddingOf(context).top + 8,
                    left: 12,
                    child: IconButton(
                        key: const Key('feed-recommendations-info'),
                        tooltip: context.l10n.recoDisclosure,
                        icon:
                            const Icon(Icons.info_outline, color: Colors.white),
                        onPressed: () => openLegalPage(recommendationsUrl))),
                if (_loadingMore)
                  const Positioned(
                    bottom: 20,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: CircularProgressIndicator(),
                    ),
                  ),
              ]),
            ),
          ),
        );
      },
    );
  }

  void _pageChange(int idx) {
    _playerController.pauseCurrentVideo();
    _playerController.setCurVideoVidByIndex(idx);
    final controller = _playerController.getVideoControllerByIndex(idx);
    _track(controller!, swiped: true);
    if (widget.active) controller.play();
    _playerController.focusOn(idx);
    if (_feedService.hasMore && idx > _playerController.videoCount - 3) {
      loadMore();
    }
  }
}
