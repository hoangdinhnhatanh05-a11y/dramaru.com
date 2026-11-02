import 'package:phim_ngan_ai/src/service/playback_engagement.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';
import 'package:video_player/video_player.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';

Logger _logger = Logger();

enum PlaybackState { stopped, playing, paused, error }

enum LoadState { unknown, playable, stalled, error }

class VideoController extends ChangeNotifier {
  // video config
  VideoMeta videoMeta;

  DramaMeta? dramaMeta;

  // playable url (HLS or MP4); null while the episode is locked
  String? source;

  VideoPlayerController? _player;

  Future<void>? _initFuture;
  Future<void>? _retryFuture;
  int _seekRevision = 0;
  final Future<VideoMeta> Function()? refreshVideo;

  bool _didStartToPlay = false;
  PlaybackEngagement _engagement = PlaybackEngagement();
  final Stopwatch _clock = Stopwatch()..start();
  String? _engagementOwner;
  Duration get playedTime => _engagement.played;
  VoidCallback? onFeedOpen;
  VoidCallback? onFeedFirstCompleted;
  bool _feedCompleted = false;

  void markFeedOpen() => onFeedOpen?.call();

  bool _didVideoReady = false;

  // whether the user/page wants this video playing; guards against play()
  // finishing after the page was already swiped away
  bool _wantPlay = false;

  bool _looping = true;

  bool _disposed = false;

  bool _completedNotified = false;

  // position to restore after release() + init()
  Duration _resumeAt = Duration.zero;

  PlaybackState? _playStatus;

  LoadState? _loadStatus;

  Duration position = Duration.zero;

  // end of the buffered range, shown as the secondary track of the slider
  Duration positionDuration = Duration.zero;

  PlaySpeed speed = PlaySpeed.NORMAL;

  // HLS picks the quality automatically, so there is nothing to choose from
  final List<VideoResolution> resTypes = [];

  VideoResolution resolution = VideoResolution.AUTO;

  // called once when a non-looping video reaches its end
  VoidCallback? onCompleted;

  VideoController(
      {required this.videoMeta,
      required this.dramaMeta,
      this.source,
      this.refreshVideo,
      ScreenProtectionService? protection})
      : _protection = protection ?? screenProtection {
    _protection.addListener(_onProtectionChanged);
  }

  final ScreenProtectionService _protection;

  void _onProtectionChanged() {
    if (_protection.blocked) pause();
  }

  get didStartToPlay => _didStartToPlay;

  bool get didVideoReady => _didVideoReady;

  bool get isVertical => videoMeta.height! > videoMeta.width!;

  get isVip => videoMeta.vip == true;

  Duration get duration {
    final playerDuration = _player?.value.duration;
    if (playerDuration != null && playerDuration > Duration.zero) {
      return playerDuration;
    }
    return Duration(milliseconds: ((videoMeta.duration ?? 0) * 1000).round());
  }

  PlaybackState? getPlayStatus() {
    return _playStatus;
  }

  LoadState? getLoadStatus() {
    return _loadStatus;
  }

  Widget getPlayView() {
    return _PlayView(controller: this);
  }

  // Creates the native player and buffers the start of the video without
  // playing it, so swiping to the next episode starts instantly.
  Future<void> init() {
    if (source == null || _disposed) {
      return Future.value();
    }
    return _initFuture ??= _create();
  }

  Future<void> _create() async {
    final player = VideoPlayerController.networkUrl(Uri.parse(source!));
    _player = player;
    player.addListener(_onPlayerValue);
    try {
      await player.initialize();
      if (_player != player) {
        return;
      }
      await player.setLooping(_looping);
      await player.setPlaybackSpeed(speed.speed);
      if (_resumeAt > Duration.zero) {
        await player.seekTo(_resumeAt);
      }
      _didVideoReady = true;
      _loadStatus = LoadState.playable;
      _notify();
    } catch (e) {
      _logger.e('init video failed: $e');
      if (_player == player) {
        _playStatus = PlaybackState.error;
        _loadStatus = LoadState.error;
        _notify();
      }
    }
  }

  Future<void> startToPlay() async {
    await play();
  }

  Future<void> play() async {
    if (source == null || _disposed || _protection.blocked) {
      return;
    }
    _wantPlay = true;
    if (!_didStartToPlay) {
      _didStartToPlay = true;
      _notify();
    }
    await init();
    final player = _player;
    if (!_wantPlay ||
        _protection.blocked ||
        player == null ||
        !player.value.isInitialized) {
      return;
    }
    _completedNotified = false;
    await player.play();
    // Capture can begin while the platform play call is in flight.
    if (_protection.blocked || !_wantPlay || _disposed) await player.pause();
  }

  pause() {
    _wantPlay = false;
    _engagement.discontinuity();
    _player?.pause();
  }

  void _onPlayerValue() {
    final player = _player;
    if (player == null) {
      return;
    }
    final value = player.value;
    if (_protection.blocked && value.isPlaying) {
      pause();
    }
    if (value.hasError) {
      _logger.e('video error: ${value.errorDescription}');
      _playStatus = PlaybackState.error;
      _loadStatus = LoadState.error;
    } else {
      _playStatus = value.isPlaying
          ? PlaybackState.playing
          : (value.isInitialized
              ? PlaybackState.paused
              : PlaybackState.stopped);
      _loadStatus = value.isBuffering && _wantPlay
          ? LoadState.stalled
          : (value.isInitialized ? LoadState.playable : LoadState.unknown);
    }
    final owner = account.userId;
    if (_engagementOwner != owner) {
      _engagementOwner = owner;
      _engagement = PlaybackEngagement();
    }
    if (_engagement.sample(
            position: value.position,
            at: _clock.elapsed,
            playing: _wantPlay &&
                value.isPlaying &&
                !value.isBuffering &&
                !_protection.blocked,
            speed: value.playbackSpeed) &&
        owner != null) {
      unawaited(Request.rpc('record_play', {'p_episode_id': videoMeta.vid})
          .catchError((_) => null));
    }
    if (value.isInitialized) position = value.position;
    if (!_feedCompleted &&
        value.duration > Duration.zero &&
        (value.isCompleted ||
            value.position >=
                value.duration - const Duration(milliseconds: 500))) {
      _feedCompleted = true;
      onFeedFirstCompleted?.call();
    }

    positionDuration =
        value.buffered.isEmpty ? Duration.zero : value.buffered.last.end;
    if (!_protection.blocked &&
        !_looping &&
        value.isCompleted &&
        !_completedNotified) {
      _completedNotified = true;
      onCompleted?.call();
    }
    _notify();
  }

  void setDramaMeta(DramaMeta? meta) {}

  // Frees the native player but keeps the metadata, so a far-away page in a
  // long feed does not hold memory. The next play() creates it again.
  Future<void> release() async {
    final player = _player;
    if (player == null) {
      return;
    }
    _engagement.discontinuity();
    _resumeAt = player.value.isInitialized ? player.value.position : _resumeAt;
    _player = null;
    _initFuture = null;
    _wantPlay = false;
    _didStartToPlay = false;
    _didVideoReady = false;
    _playStatus = null;
    _loadStatus = null;
    player.removeListener(_onPlayerValue);
    _notify();
    await player.dispose();
  }

  void close() {
    release();
  }

  // after a network or source error: rebuild the player and play again
  Future<void> retry() =>
      _retryFuture ??= _retry().whenComplete(() => _retryFuture = null);

  Future<void> _retry() async {
    try {
      await release();
      final fresh = await refreshVideo?.call();
      if (_disposed) return;
      if (fresh != null) {
        videoMeta = fresh;
        source = fresh.vip == true ? null : fresh.playUrl;
        if (source == null) throw StateError('Episode is no longer available');
      }
      await play();
    } catch (_) {
      if (!_disposed) {
        _playStatus = PlaybackState.error;
        _loadStatus = LoadState.error;
        _notify();
      }
    }
  }

  Future<void> seekToTimeMs(double time) async {
    if (_disposed || !time.isFinite) return;
    _engagement.discontinuity();
    final revision = ++_seekRevision;
    final target = Duration(milliseconds: time < 0 ? 0 : time.round());
    _resumeAt = target;
    position = target;
    _notify();
    await init();
    if (_disposed || revision != _seekRevision) return;
    await _player?.seekTo(target);
  }

  Future<Duration> getPosition() async {
    return _player?.value.position ?? Duration.zero;
  }

  Future<Duration> getPlayableDuration() async {
    return positionDuration;
  }

  Future<Duration> getCurrentPlaybackTime() async {
    return getPosition();
  }

  Future<void> setCurrentResolution(VideoResolution newResolution) async {
    resolution = newResolution;
    _notify();
  }

  Future<void> setStartTimeMs(double time) async {
    if (!_disposed && time.isFinite) {
      _resumeAt = Duration(milliseconds: time < 0 ? 0 : time.round());
    }
  }

  Future<void> setLooping(bool looping) async {
    _looping = looping;
    await _player?.setLooping(looping);
  }

  Future<void> setPlaybackSpeed(PlaySpeed newSpeed) async {
    speed = newSpeed;
    _notify();
    await _player?.setPlaybackSpeed(speed.speed);
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _protection.removeListener(_onProtectionChanged);
    final player = _player;
    _player = null;
    player?.removeListener(_onPlayerValue);
    player?.dispose();
    super.dispose();
  }
}

class _PlayView extends StatelessWidget {
  const _PlayView({required this.controller});

  final VideoController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final player = controller._player;
        if (player == null || !player.value.isInitialized) {
          return const SizedBox.expand();
        }
        final size = player.value.size;
        return SizedBox.expand(
          child: FittedBox(
            // vertical dramas fill the phone screen like DramaBox; landscape
            // videos keep their full frame
            fit: controller.isVertical ? BoxFit.cover : BoxFit.contain,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: VideoPlayer(player),
            ),
          ),
        );
      },
    );
  }
}
