import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/consent_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/playback_scope.dart';
import 'package:phim_ngan_ai/src/service/playback_settings_service.dart';
import 'package:flutter/foundation.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/feed_signal_service.dart';
import 'package:phim_ngan_ai/src/service/feed_progress_policy.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_plan.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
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
import 'package:phim_ngan_ai/src/widgets/cover_image.dart';
import 'package:logger/logger.dart';

final Logger _logger = Logger();

class FeedView extends StatefulWidget {
  const FeedView({super.key, required this.active, this.activeListenable});

  final bool active;
  final ValueListenable<bool>? activeListenable;

  static const routeName = '/feed';

  @override
  State<FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends State<FeedView> {
  late FeedService _feedService;

  LoadStatus _loadStatus = LoadStatus.LOADING;

  late bool _loadingMore = false;

  final PageController _pageController = PageController(keepPage: false);
  int _feedRevision = 0;
  int _index = 0;

  late final PlayerController _playerController;
  late final PlaybackScope _playback;
  bool _networkInterrupt = false;
  late final FeedSignalBuffer _signals = FeedSignalBuffer(
      send: (events) async {
        await Request.rpc('record_feed_signals', {'p_events': events})
            .timeout(const Duration(seconds: 10));
      },
      owner: () => account.userId,
      enabled: () =>
          account.isRegistered && consent.recommendationsEnabled.value);
  FeedExposure? _exposure;
  VideoController? _tracked;
  String? _trackedOwner;
  Duration _lastPlayed = Duration.zero;
  Timer? _exposureTimer;
  final Stopwatch _visibleClock = Stopwatch()..start();
  Duration _lastTick = Duration.zero;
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
    if (_playback.allowed) {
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
    final meta = current.dramaMeta;
    final dramaId = meta?.dramaId;
    if (dramaId == null || dramaId.isEmpty) return;
    if (target == FeedProgressTarget.episodeView) {
      if (!account.isRegistered) return;
      unawaited(Request.rpc('record_feed_view', {
        'p_drama_id': dramaId,
        'p_position_seconds': seconds,
      }).catchError((_) => null));
    } else if (target == FeedProgressTarget.continueWatching) {
      final total = meta?.dramaLength ?? 0;
      final duration = current.duration.inSeconds;
      final finished = total == 1 && duration > 0 && seconds >= duration - 3;
      unawaited(reminders.recordWatch(
          owner,
          finished
              ? null
              : WatchReminder(
                  dramaId: dramaId,
                  episode: 1,
                  seconds: seconds,
                  watchedAt: DateTime.now(),
                  title: meta?.dramaTitle,
                  isAdult: meta?.isAdult ?? false)));
      if (!account.isRegistered) return;
      unawaited(library
          .saveProgress(dramaId, 1, seconds, owner: owner)
          .catchError((_) {}));
    }
  }

  void _notInterested(VideoController controller) {
    final id = controller.dramaMeta?.dramaId;
    if (id == null || id.isEmpty) return;
    if (_exposure?.dramaId == id) {
      _exposure!.hide();
    } else {
      _signals.add(id, 'hide');
    }
    unawaited(_signals.flush());
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(context.l10n.feedNotInterestedDone)),
        );
    }
    if (_index + 1 < _playerController.videoCount &&
        _pageController.hasClients) {
      unawaited(_pageController.nextPage(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ));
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
    _feedRevision++;
    _loadingMore = false;
    setState(() => _loadStatus = LoadStatus.LOADING);
    _initFeedData();
  }

  StreamSubscription<List<ConnectivityResult>>? _connectivity;

  void _syncTab() {
    _playback.active = widget.activeListenable?.value ?? widget.active;
  }

  void _pausePlayback() {
    _saveFeedProgress(force: true);
    unawaited(_signals.flush());
    _playerController.pauseAll();
    _playerController
        .releaseAllExcept(_playerController.getCurrentVideoController());
  }

  void _resumePlayback() {
    final controller = _playerController.getCurrentVideoController();
    if (controller == null) return;
    _track(controller);
    controller.play();
    if (_playerController.videoCount > _index) {
      _playerController.focusOn(_index);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playback.bind(context);
  }

  @override
  void didUpdateWidget(covariant FeedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeListenable != oldWidget.activeListenable) {
      oldWidget.activeListenable?.removeListener(_syncTab);
      widget.activeListenable?.addListener(_syncTab);
    }
    _syncTab();
  }

  @override
  void initState() {
    super.initState();

    _playback =
        PlaybackScope(onHidden: _pausePlayback, onVisible: _resumePlayback);
    _playerController = PlayerController(
        canPlay: () => mounted && _playback.allowed,
        onReturned: (c) {
          _configureFeedController(c);
          if (mounted &&
              _playback.allowed &&
              _playerController.getCurrentVideoController() == c) {
            c.play();
          }
        });
    widget.activeListenable?.addListener(_syncTab);
    _syncTab();
    consent.recommendationChanges.addListener(_onRecommendationsChanged);
    playbackSettings.addListener(_configureAllFeedControllers);
    _exposureTimer = Timer.periodic(
        const Duration(milliseconds: 250), (_) => _tickExposure());

    _feedService = FeedService();
    _initFeedData();
    _connectivity = Connectivity()
        .onConnectivityChanged
        .listen((List<ConnectivityResult> result) {
      if (!mounted) {
        return;
      }
      if (result.contains(ConnectivityResult.none)) {
        _networkInterrupt = true;
        Fluttertoast.showToast(
          msg: context.l10n.networkLost,
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
        );
        _logger.i('[feed page]: network interrupt');
      } else {
        // the first load failed while offline: try again by itself
        if (_loadStatus == LoadStatus.FAILED) _retryFirstLoad();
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

  @override
  void dispose() {
    widget.activeListenable?.removeListener(_syncTab);
    _playback.dispose();
    _saveFeedProgress(force: true);
    _exposure?.leave(swiped: false);
    _exposureTimer?.cancel();
    consent.recommendationChanges.removeListener(_onRecommendationsChanged);
    playbackSettings.removeListener(_configureAllFeedControllers);
    unawaited(_signals.flush().whenComplete(_signals.dispose));
    super.dispose();
    _connectivity?.cancel();
    _feedService.dispose();
    _playerController.dispose();
    _pageController.dispose();
  }

  _initFeedData() async {
    final revision = ++_requestRevision;
    RequestStatus res;
    try {
      await consent.flush();
      if (!mounted || revision != _requestRevision) return;
      res = await _feedService.loadFeed(minItems: 1);
    } catch (e) {
      _logger.w('[feed page]: first load failed: $e');
      res = RequestStatus.FAILED;
    }
    if (!mounted || revision != _requestRevision) {
      return;
    }
    if (res == RequestStatus.SUCCESS) {
      _loadStatus = LoadStatus.SUCCESS;
      _replaceVideos();
      if (_feedService.feedCount < DEFAULT_FEED_PAGE_SIZE &&
          _feedService.hasMore) {
        unawaited(loadMore());
      }
    } else {
      if (_feedService.feedCount == 0) _loadStatus = LoadStatus.FAILED;
    }
    setState(() {});
  }

  void _retryFirstLoad() {
    if (!mounted) return;
    setState(() => _loadStatus = LoadStatus.LOADING);
    _initFeedData();
  }

  Future<void> _handleRefresh() async {
    _saveFeedProgress(force: true);
    final revision = ++_requestRevision;
    _loadingMore = false;
    final failed = context.l10n.loadFailed;
    _exposure?.leave(swiped: false);
    _tracked = null;
    _feedService.dispose();
    await consent.flush();
    if (!mounted || revision != _requestRevision) return;
    final res = await _feedService.loadFeed();
    if (!mounted || revision != _requestRevision) {
      return;
    }
    if (res == RequestStatus.SUCCESS) {
      _loadStatus = LoadStatus.SUCCESS;
      _replaceVideos();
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

  void _configureAllFeedControllers() {
    for (var i = 0; i < _playerController.videoCount; i++) {
      final c = _playerController.getVideoControllerByIndex(i);
      if (c != null) _configureFeedController(c);
    }
  }

  void _configureFeedController(VideoController c) {
    final total = c.dramaMeta?.dramaLength ?? 0;
    final order = c.videoMeta.order ?? 1;
    final hasNextEpisode = total == 0 || total > order;
    unawaited(c.setLooping(playbackSettings.replayOnEnd || !hasNextEpisode));
    c.onCompleted = () => _onFeedEpisodeCompleted(c);
  }

  void _onFeedEpisodeCompleted(VideoController c) {
    if (!mounted ||
        !_playback.allowed ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (_playerController.getCurrentVideoController() != c) return;
    final total = c.dramaMeta?.dramaLength ?? 0;
    final order = c.videoMeta.order ?? 1;
    final hasNextEpisode = total == 0 || total > order;
    if (playbackSettings.replayOnEnd || !hasNextEpisode) {
      unawaited(c.seekTo(Duration.zero).then((_) => c.play()));
      return;
    }
    c.markFeedOpen();
    c.pause();
    unawaited(c.seekTo(Duration.zero));
    Navigator.pushNamed(context, '/drama_player', arguments: {
      'order': order + 1,
      'dramaMeta': c.dramaMeta,
      'autoAdvancePrompt': true,
    });
  }

  void _replaceVideos() {
    _tracked?.onFeedOpen = null;
    _tracked?.onFeedFirstCompleted = null;
    _tracked = null;
    _playerController.dispose();
    _playerController.addVideos(_feedService.getFeedList());
    _configureAllFeedControllers();
    if (_playerController.videoCount > 0) {
      _index = 0;
      _playerController.setCurVideoVidByIndex(0);
      _resumePlayback();
      _precacheCovers(0, 2);
    }
    // New controllers must get new page state (including episode-list state)
    // and refresh must return to the first film, even from the last page.
    _feedRevision++;
  }

  scrollBottomHandler() async {
    if (!_pageController.hasClients ||
        (_pageController.page ?? 0).truncate() != _feedService.feedCount - 1) {
      return;
    }
    loadMore(showLoading: true);
  }

  loadMore({showLoading = false}) async {
    if (_loadingMore || !_feedService.hasMore) {
      return;
    }
    _loadingMore = true;
    final revision = _requestRevision;
    final failed = context.l10n.loadFailed;
    if (showLoading) {
      setState(() {});
    }
    final res = await _feedService.loadFeed();
    if (!mounted || revision != _requestRevision) {
      return;
    }
    if (res == RequestStatus.SUCCESS) {
      _loadingMore = false;
      final feedList = _feedService.getFeedList();
      _playerController.addVideos(feedList);
      _configureAllFeedControllers();
      _playerController.focusOn(_index);
      _precacheCovers(_index + 1, _index + 2);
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
        key: const Key('feed-load-failed'),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(context.l10n.loadFailed),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('feed-retry'),
            onPressed: _retryFirstLoad,
            child: Text(context.l10n.retry),
          ),
        ]),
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
              if (notification is OverscrollNotification &&
                  notification.overscroll > 0) {
                scrollBottomHandler();
              }
              return false;
            },
            child: RefreshIndicator.adaptive(
              onRefresh: _handleRefresh,
              child: Stack(children: [
                PageView.builder(
                    key: ValueKey(_feedRevision),
                    physics: const AlwaysScrollableScrollPhysics(),
                    scrollDirection: Axis.vertical,
                    allowImplicitScrolling: true,
                    itemCount: _playerController.videoCount,
                    controller: _pageController,
                    onPageChanged: _pageChange,
                    itemBuilder: (context, idx) {
                      final controller =
                          _playerController.getVideoControllerByIndex(idx)!;
                      return VerticalVideoPage(
                          key: ObjectKey(controller),
                          videoController: controller,
                          onNotInterested: account.isRegistered &&
                                  consent.recommendationsEnabled.value
                              ? () => _notInterested(controller)
                              : null);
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
    _index = idx;
    _playerController.pauseCurrentVideo();
    _playerController.setCurVideoVidByIndex(idx);
    final controller = _playerController.getVideoControllerByIndex(idx);
    _track(controller!, swiped: true);
    controller.play();
    _playerController.focusOn(idx);
    _precacheCovers(idx + 1, idx + 2);
    if (_feedService.hasMore && idx > _playerController.videoCount - 3) {
      loadMore();
    }
  }

  void _precacheCovers(int from, int to) {
    if (!mounted) return;
    final count = _playerController.videoCount;
    for (var i = from; i <= to && i < count; i++) {
      final url =
          _playerController.getVideoControllerByIndex(i)?.videoMeta.coverUrl;
      CoverImage.precache(context, url);
    }
  }
}
