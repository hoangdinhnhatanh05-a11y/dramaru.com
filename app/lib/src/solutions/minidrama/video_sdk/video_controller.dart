import 'package:phim_ngan_ai/src/service/playback_engagement.dart';
import 'package:phim_ngan_ai/src/service/playback_wakelock.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:video_player/video_player.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';

Logger _logger = Logger();

enum PlaybackState { stopped, playing, paused, error }

enum LoadState { unknown, playable, stalled, error }

class _Ticker extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// The PlayerController that created a VideoController and gets it back
/// after lending it to another screen.
abstract class VideoOwner {
  void takeBack(VideoController controller);
}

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
  int _playRevision = 0;
  final Future<VideoMeta> Function()? refreshVideo;
  bool Function()? canPlay;
  VideoOwner? owner;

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

  bool _didRenderFrame = false;

  bool _frameCallbackScheduled = false;

  final _Ticker _progress = _Ticker();
  Listenable get progress => _progress;

  (PlaybackState?, LoadState?, bool, bool, bool, bool, String?)? _coarseState;

  bool likedLocally = false;
  int? likeCount;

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

  // Signed CDN links (…?md5=…&expires=<unix seconds>) stop working after
  // cdn_link_ttl_seconds (6 h), e.g. while the app sat in the background.
  // An expired link is replaced before a player is made from it, and a
  // playback error renews the link by itself once (APP-12). At most one
  // renewal per [_renewInterval], so a broken episode cannot loop: a second
  // failure shows the error and waits for «Повторить».
  static const _expiryMargin = Duration(minutes: 5);
  static const _renewInterval = Duration(minutes: 5);
  final DateTime Function() _now;
  DateTime? _renewedAt;
  // release() and dispose(): a player made after either is not wanted
  int _releases = 0;

  // Dubbed episodes: play_url is an HLS master playlist with one audio track
  // per language (videoMeta.audioTracks); subtitles are separate WebVTT files.
  // The viewer's choice (mediaLanguage) applies to every player at once.
  int _langRevision = 0;
  // language of the subtitles loaded into the current player, null = none
  String? _captionsLang;
  // WebVTT text by "<vid>:<lang>", so swiping back does not download it again
  static final Map<String, String> _vttCache = {};
  static final http.Client _vttClient = http.Client();

  VideoController(
      {required this.videoMeta,
      required this.dramaMeta,
      this.source,
      this.refreshVideo,
      this.canPlay,
      ScreenProtectionService? protection,
      @visibleForTesting DateTime Function()? now})
      : _protection = protection ?? screenProtection,
        _now = now ?? DateTime.now {
    _protection.addListener(_onProtectionChanged);
    mediaLanguage.addListener(_onLanguageChanged);
  }

  bool get _sourceExpired {
    // CDN links carry expires=, HLS playlists of dubbed episodes exp=
    final query = Uri.tryParse(source ?? '')?.queryParameters ?? const {};
    final expires = int.tryParse(query['expires'] ?? query['exp'] ?? '');
    if (expires == null) return false;
    final at = DateTime.fromMillisecondsSinceEpoch(expires * 1000, isUtc: true);
    return !_now().isBefore(at.subtract(_expiryMargin));
  }

  bool get _mayRenew {
    final last = _renewedAt;
    return refreshVideo != null &&
        (last == null || _now().difference(last).abs() >= _renewInterval);
  }

  // A new signed link for this episode from the server.
  Future<void> _renewSource() async {
    _renewedAt = _now();
    final fresh = await refreshVideo!.call();
    if (_disposed) return;
    videoMeta = fresh;
    source = fresh.vip == true ? null : fresh.playUrl;
    if (source == null) throw StateError('Episode is no longer available');
  }

  // After a playback error: renew the link and play again, once.
  void _renewAfterError() {
    if (!_wantPlay || !_allowed || _retryFuture != null || !_mayRenew) return;
    _renewedAt = _now();
    // not from inside the native player's listener: retry() disposes it
    Future.microtask(retry);
  }

  final ScreenProtectionService _protection;

  bool get _allowed =>
      !_disposed && !_protection.blocked && (canPlay?.call() ?? true);

  void _onProtectionChanged() {
    if (_protection.blocked) pause();
  }

  get didStartToPlay => _didStartToPlay;

  bool get didVideoReady => _didVideoReady;

  bool get didRenderFrame => _didRenderFrame;

  bool get looping => _looping;

  bool get canHandOff =>
      !_disposed &&
      !isVip &&
      source != null &&
      _didVideoReady &&
      (_player?.value.isInitialized ?? false);

  // The server always sends a size (orientation default); a missing one is
  // treated as a portrait 9:16 episode instead of a null check failure.
  bool get isVertical => (videoMeta.height ?? 16) > (videoMeta.width ?? 9);

  double get aspectRatio {
    final width = videoMeta.width, height = videoMeta.height;
    return width != null && height != null && width > 0 && height > 0
        ? width / height
        : 9 / 16;
  }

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

  @visibleForTesting
  static String sourceWithPreferredLang(String raw, [String? lang]) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.path.endsWith('/master.m3u8')) return raw;
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'lang': lang ?? mediaLanguage.audioLang,
    }).toString();
  }

  String _sourceWithPreferredLang(String raw) =>
      sourceWithPreferredLang(raw, mediaLanguage.audioLang);

  Future<void> _create() async {
    _frameCallbackScheduled = false;
    final releases = _releases;
    if (_sourceExpired && _mayRenew) {
      try {
        await _renewSource();
      } catch (e) {
        // tried with the old link; its error renews again later
        _logger.w('renew video link failed: $e');
      }
      if (_disposed || releases != _releases || source == null) {
        // released meanwhile: the next init() starts over
        _initFuture = null;
        return;
      }
    }
    final player = VideoPlayerController.networkUrl(
        Uri.parse(_sourceWithPreferredLang(source!)));
    _player = player;
    player.addListener(_onPlayerValue);
    try {
      await player.initialize();
      if (_player != player) {
        return;
      }
      await player.setLooping(_looping);
      if (speed.speed != 1.0) {
        await player.setPlaybackSpeed(speed.speed);
      }
      if (_player != player) return;
      if (_resumeAt > Duration.zero) {
        await player.seekTo(_resumeAt);
      }
      if (_player != player) return;
      if (_resumeAt > Duration.zero) {
        _didRenderFrame = true;
      }
      _captionsLang = null;
      await _applyLanguage(player);
      if (_player != player) return;
      _didVideoReady = true;
      _loadStatus = LoadState.playable;
      _notify();
    } catch (e) {
      _logger.e('init video failed: $e');
      if (_player == player) {
        _playStatus = PlaybackState.error;
        _loadStatus = LoadState.error;
        _notify();
        _renewAfterError();
      }
    }
  }

  Future<void> startToPlay() async {
    await play();
  }

  Future<void> play() async {
    if (source == null || !_allowed) {
      return;
    }
    // back after hours in the background: the link of the existing player
    // has expired, take a fresh one and go on from the same position
    if (_player != null &&
        _retryFuture == null &&
        _sourceExpired &&
        _mayRenew) {
      _renewedAt = _now();
      return retry();
    }
    final revision = ++_playRevision;
    _wantPlay = true;
    if (!_didStartToPlay) {
      _didStartToPlay = true;
      _notify();
    }
    await init();
    final player = _player;
    if (revision != _playRevision || !_wantPlay || !_allowed) {
      return;
    }
    if (player == null || !player.value.isInitialized) {
      // preloaded earlier from a link that failed (or expired) since
      if (_loadStatus == LoadState.error) _renewAfterError();
      return;
    }
    await player.setVolume(1);
    if (revision != _playRevision || !_wantPlay || !_allowed) return;
    _completedNotified = false;
    await player.play();
    // The tab/route/player can change while a native play call is in flight.
    if (!_allowed || !_wantPlay || _player != player) {
      await player.setVolume(0);
      await player.pause();
    }
  }

  pause() {
    _playRevision++;
    _wantPlay = false;
    _engagement.discontinuity();
    // Keep an in-flight native play silent even before its Future completes.
    _player?.setVolume(0);
    _player?.pause();
  }

  void _onPlayerValue() {
    final player = _player;
    if (player == null) {
      return;
    }
    final value = player.value;
    if ((!_allowed || !_wantPlay) && value.isPlaying) {
      pause();
      return;
    }
    if (value.hasError) {
      _logger.e('video error: ${value.errorDescription}');
      _playStatus = PlaybackState.error;
      _loadStatus = LoadState.error;
      _renewAfterError();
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
    playbackWakelock.setPlaying(this, _playStatus == PlaybackState.playing);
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
        owner != null &&
        account.isRegistered) {
      unawaited(Request.rpc('record_play', {'p_episode_id': videoMeta.vid})
          .catchError((_) => null));
    }
    if (value.isInitialized) {
      position = value.position;
      if (!_didRenderFrame && value.position > Duration.zero) {
        _didRenderFrame = true;
      } else if (!_didRenderFrame &&
          !_frameCallbackScheduled &&
          value.isPlaying &&
          !value.isBuffering &&
          value.size.width > 0) {
        _frameCallbackScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _frameCallbackScheduled = false;
          if (!_disposed &&
              (_player?.value.isInitialized ?? false) &&
              !_didRenderFrame) {
            _didRenderFrame = true;
            _notify();
          }
        });
      }
    }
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
    if (_allowed &&
        _wantPlay &&
        !_looping &&
        value.isCompleted &&
        !_completedNotified) {
      _completedNotified = true;
      onCompleted?.call();
    }
    final coarse = (
      _playStatus,
      _loadStatus,
      value.isInitialized,
      value.hasError,
      _didVideoReady,
      _didRenderFrame,
      _captionsLang,
    );
    if (coarse != _coarseState) {
      _coarseState = coarse;
      _notify();
    }
    if (!_disposed) {
      _progress.tick();
    }
  }

  void setDramaMeta(DramaMeta? meta) {}

  // ---------------------------------------------------------------- languages

  /// Languages of this episode (empty for episodes with one soundtrack).
  List<MediaTrack> get audioTracks => videoMeta.audioTracks;

  /// The language being played: the viewer's choice if the episode has it.
  MediaTrack? get currentTrack => mediaLanguage.pick(audioTracks);

  /// Available WebVTT subtitles for this episode.
  List<MediaTrack> get subtitleTracks => [
        for (final s in videoMeta.subtitles)
          if (s.url != null) s,
      ];

  /// The subtitle track currently chosen for this episode.
  MediaTrack? get currentSubtitle =>
      mediaLanguage.pickSubtitle(subtitleTracks, audio: currentTrack);

  /// Whether this episode has any subtitles (once the episode is unlocked).
  bool get hasSubtitles => subtitleTracks.isNotEmpty;

  /// Subtitle text to show now ('' when none).
  String get captionText {
    final player = _player;
    if (player == null ||
        _captionsLang == null ||
        !player.value.isInitialized) {
      return '';
    }
    return player.value.caption.text;
  }

  void _onLanguageChanged() {
    final player = _player;
    if (player != null && player.value.isInitialized) {
      unawaited(_applyLanguage(player));
    }
    _notify();
  }

  // Selects the audio track of the chosen language and loads (or removes) its
  // subtitles. The audio switch is awaited (fast, local); subtitles download
  // in the background and appear when ready.
  Future<void> _applyLanguage(VideoPlayerController player) async {
    final revision = ++_langRevision;
    final track = currentTrack;
    if (audioTracks.length <= 1) {
      unawaited(_applySubtitles(player, track, revision));
      return;
    }
    if (track != null) {
      try {
        if (player.isAudioTrackSupportAvailable()) {
          final options = await player.getAudioTracks();
          if (_player != player || revision != _langRevision) return;
          VideoAudioTrack? match;
          for (final o in options) {
            if (o.label == track.name) match ??= o;
          }
          final code = track.hlsLang.toLowerCase();
          for (final o in options) {
            final language = (o.language ?? '').toLowerCase();
            if (language == code || language.startsWith('$code-')) match ??= o;
          }
          if (match != null && !match.isSelected) {
            await player.selectAudioTrack(match.id);
          }
        }
      } catch (e) {
        _logger.w('select audio track failed: $e');
      }
    }
    if (_player != player || revision != _langRevision) return;
    unawaited(_applySubtitles(player, track, revision));
  }

  Future<void> _applySubtitles(
      VideoPlayerController player, MediaTrack? track, int revision) async {
    final sub = mediaLanguage.pickSubtitle(subtitleTracks, audio: track);
    if (sub?.lang == _captionsLang) return;
    try {
      if (sub == null) {
        _captionsLang = null;
        await player.setClosedCaptionFile(null);
      } else {
        final key = '${videoMeta.vid}:${sub.lang}';
        final text = _vttCache[key] ?? await _downloadVtt(sub.url!);
        if (_player != player || revision != _langRevision) return;
        if (_vttCache.length > 80) _vttCache.remove(_vttCache.keys.first);
        _vttCache[key] = text;
        await player
            .setClosedCaptionFile(Future.value(WebVTTCaptionFile(text)));
        _captionsLang = sub.lang;
      }
    } catch (e) {
      _logger.w('load subtitles failed: $e');
    }
    _notify();
  }

  static Future<String> _downloadVtt(String url) async {
    final res = await _vttClient
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw StateError('subtitles HTTP ${res.statusCode}');
    }
    var text = utf8.decode(res.bodyBytes);
    if (text.startsWith('﻿')) text = text.substring(1);
    if (!text.startsWith('WEBVTT')) {
      throw const FormatException('not a WebVTT file');
    }
    return text;
  }

  // Frees the native player but keeps the metadata, so a far-away page in a
  // long feed does not hold memory. The next play() creates it again.
  Future<void> release() async {
    pause();
    _seekRevision++;
    _releases++;
    final player = _player;
    if (player == null) {
      return;
    }
    _engagement.discontinuity();
    _resumeAt = player.value.isInitialized ? player.value.position : _resumeAt;
    _player = null;
    _initFuture = null;
    _captionsLang = null;
    _wantPlay = false;
    playbackWakelock.setPlaying(this, false);
    _didStartToPlay = false;
    _didVideoReady = false;
    _didRenderFrame = false;
    _frameCallbackScheduled = false;
    _coarseState = null;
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
  Future<void> retry() {
    if (!_allowed) return Future.value();
    return _retryFuture ??= _retry().whenComplete(() => _retryFuture = null);
  }

  Future<void> _retry() async {
    final released = release();
    final revision = _playRevision;
    try {
      await released;
      if (!_allowed || revision != _playRevision) return;
      if (refreshVideo != null) {
        final fresh = await refreshVideo!.call();
        if (!_allowed || revision != _playRevision) return;
        _renewedAt = _now();
        videoMeta = fresh;
        source = fresh.vip == true ? null : fresh.playUrl;
        if (source == null) throw StateError('Episode is no longer available');
      }
      await play();
    } catch (_) {
      if (_allowed && revision == _playRevision) {
        _playStatus = PlaybackState.error;
        _loadStatus = LoadState.error;
        _notify();
      }
    }
  }

  Future<void> seekTo(Duration target) =>
      seekToTimeMs(target.inMilliseconds.toDouble());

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

  /// Computes the subtitle vertical center offset from the bottom of [boxSize]
  /// and whether compact styling should be used (landscape video in portrait).
  @visibleForTesting
  static ({double bottomCenter, bool compact}) subtitleLayout({
    required Size boxSize,
    required Size videoSize,
    required bool isVertical,
  }) {
    final boxW = boxSize.width;
    final boxH = boxSize.height;
    if (boxW <= 0 || boxH <= 0) {
      return (bottomCenter: 0, compact: false);
    }
    final vidW =
        videoSize.width > 0 ? videoSize.width : (isVertical ? 9.0 : 16.0);
    final vidH =
        videoSize.height > 0 ? videoSize.height : (isVertical ? 16.0 : 9.0);

    if (isVertical) {
      // Matches BoxFit.cover: video fills boxSize, cropping equally top/bottom if taller.
      final scale = math.max(boxW / vidW, boxH / vidH);
      final renderedH = vidH * scale;
      final cropBottom = (renderedH - boxH) / 2.0;
      final raw = renderedH * 0.25 - cropBottom;
      final minBottom = math.min(110.0, boxH * 0.5);
      final maxBottom = math.max(minBottom, boxH - 48.0);
      return (
        bottomCenter: raw.clamp(minBottom, maxBottom).toDouble(),
        compact: false,
      );
    } else {
      // Matches BoxFit.contain: full frame visible, with optional top/bottom letterbox.
      final scale = math.min(boxW / vidW, boxH / vidH);
      final renderedH = vidH * scale;
      final letterboxBottom = math.max(0.0, (boxH - renderedH) / 2.0);
      final raw = letterboxBottom + renderedH * 0.12;
      final minBottom = math.min(letterboxBottom + 14.0, boxH * 0.5);
      final maxBottom = math.max(minBottom, letterboxBottom + renderedH - 20.0);
      return (
        bottomCenter: raw.clamp(minBottom, maxBottom).toDouble(),
        compact: renderedH < 360.0,
      );
    }
  }

  @override
  void dispose() {
    pause();
    playbackWakelock.setPlaying(this, false);
    _seekRevision++;
    _releases++;
    _disposed = true;
    _protection.removeListener(_onProtectionChanged);
    mediaLanguage.removeListener(_onLanguageChanged);
    final player = _player;
    _player = null;
    player?.removeListener(_onPlayerValue);
    player?.dispose();
    _progress.dispose();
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
        final video = SizedBox.expand(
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
        return LayoutBuilder(
          builder: (context, constraints) {
            final subLayout = VideoController.subtitleLayout(
              boxSize: constraints.biggest,
              videoSize: size,
              isVertical: controller.isVertical,
            );
            return Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                video,
                // Centered vertically over the default subtitle band of the
                // rendered video frame (25% from bottom for 9:16 portrait,
                // 12% from bottom for 16:9 landscape).
                Positioned(
                  key: const Key('video-subtitle-anchor'),
                  left: subLayout.compact ? 12 : 16,
                  right: subLayout.compact ? 12 : 16,
                  bottom: subLayout.bottomCenter,
                  child: FractionalTranslation(
                    translation: const Offset(0, 0.5),
                    child: IgnorePointer(
                      child: ListenableBuilder(
                        listenable: controller.progress,
                        builder: (context, _) {
                          final caption = controller.captionText;
                          if (caption.isEmpty) return const SizedBox.shrink();
                          return _Subtitle(
                            text: caption,
                            compact: subLayout.compact,
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _Subtitle extends StatelessWidget {
  const _Subtitle({required this.text, this.compact = false});

  final String text;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0x99000000),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 6 : 8,
            vertical: compact ? 2 : 3,
          ),
          child: Text(
            // WebVTT may carry simple tags (<i>…</i>); show the words only
            text.replaceAll(RegExp(r'<[^>]+>'), ''),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 13.5 : 16,
              height: 1.3,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
