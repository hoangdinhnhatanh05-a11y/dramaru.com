import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'screen_protection_test.dart' show RecordingPlayer;

class RecoveryPlayer extends RecordingPlayer {
  // sources answered with an error, like a signed CDN link that has expired
  final failing = <String>{};
  final seeks = <Duration>[];
  final sources = <String?>[];
  final volumes = <int, double>{};
  @override
  Future<void> setVolume(int id, double volume) async {
    volumes[id] = volume;
  }

  @override
  Future<void> seekTo(int id, Duration position) async {
    seeks.add(position);
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final uri = options.dataSource.uri;
    sources.add(uri);
    if (!failing.contains(uri)) return super.createWithOptions(options);
    final id = events.length + 1;
    final stream = events[id] = StreamController<VideoEvent>();
    creates.add(id);
    scheduleMicrotask(() => stream.addError(
        PlatformException(code: 'VideoError', message: 'HTTP 403')));
    return id;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('playback-recovery');
  late ScreenProtectionService guard;
  late RecoveryPlayer platform;
  final controllers = <VideoController>[];
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'https://playback.example.test',
        publishableKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage()));
  });
  tearDownAll(() => Supabase.instance.dispose());
  setUp(() async {
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => false);
    guard = ScreenProtectionService(channel: channel);
    await guard.initialize();
    platform = RecoveryPlayer();
    VideoPlayerPlatform.instance = platform;
  });
  tearDown(() async {
    for (final c in controllers) {
      c.dispose();
    }
    controllers.clear();
    await Future<void>.delayed(Duration.zero);
    guard.dispose();
  });
  VideoController player(
      {Future<VideoMeta> Function()? refresh, bool Function()? canPlay}) {
    final c = VideoController(
        videoMeta: VideoMeta(vid: 'episode', width: 360, height: 640),
        dramaMeta: null,
        source: 'https://example.invalid/expired.mp4',
        protection: guard,
        canPlay: canPlay,
        refreshVideo: refresh);
    controllers.add(c);
    return c;
  }

  test('leaving during initialization cancels autoplay', () async {
    platform.initGate = Completer<void>();
    final c = player();
    final pending = c.play();
    await Future<void>.delayed(Duration.zero);
    c.pause();
    platform.initGate!.complete();
    await pending;
    expect(platform.playing, isEmpty);
  });

  test('visibility is checked again after a delayed initialization', () async {
    var visible = true;
    platform.initGate = Completer<void>();
    final c = player(canPlay: () => visible);
    final pending = c.play();
    await Future<void>.delayed(Duration.zero);
    visible = false;
    platform.initGate!.complete();
    await pending;
    expect(platform.playing, isEmpty);
    await c.play();
    expect(platform.playing, isEmpty);
    visible = true;
    await c.play();
    expect(platform.playing, hasLength(1));
  });

  test('leaving during a native play call immediately mutes and stays paused',
      () async {
    final c = player();
    await c.init();
    platform.playGate = Completer<void>();
    final pending = c.play();
    await Future<void>.delayed(Duration.zero);
    c.pause();
    expect(platform.volumes.values, everyElement(0));
    platform.playGate!.complete();
    await pending;
    expect(platform.playing, isEmpty);
    expect(platform.volumes.values, everyElement(0));
  });

  for (final action in ['pause', 'release', 'dispose']) {
    test('$action cancels a pending retry URL without resurrecting audio',
        () async {
      final fresh = Completer<VideoMeta>();
      final c = player(refresh: () => fresh.future);
      await c.play();
      final retry = c.retry();
      await Future<void>.delayed(Duration.zero);
      if (action == 'pause') c.pause();
      if (action == 'release') await c.release();
      if (action == 'dispose') {
        c.dispose();
        controllers.remove(c);
      }
      fresh.complete(VideoMeta(
          vid: 'episode',
          vip: false,
          playUrl: 'https://example.invalid/fresh.mp4'));
      await retry;
      expect(platform.playing, isEmpty);
      expect(platform.sources, hasLength(1));
    });
  }

  test(
      'an old retry cannot overwrite a new playback after leaving and returning',
      () async {
    final fresh = Completer<VideoMeta>();
    final c = player(refresh: () => fresh.future);
    await c.play();
    final retry = c.retry();
    await Future<void>.delayed(Duration.zero);
    c.pause();
    await c.play();
    final currentPlayers = platform.playing.toSet();
    fresh.complete(VideoMeta(
        vid: 'episode',
        vip: false,
        playUrl: 'https://example.invalid/stale-retry.mp4'));
    await retry;
    expect(platform.playing, currentPlayers);
    expect(platform.sources.last, endsWith('/expired.mp4'));
    c.pause();
    await Future<void>.delayed(Duration.zero);
    expect(platform.playing, isEmpty);
  });

  test('slow initialization preserves a resume target of twenty seconds',
      () async {
    platform.initGate = Completer();
    final c = player();
    final seek = c.seekToTimeMs(20000);
    await Future<void>.delayed(Duration.zero);
    platform.initGate!.complete();
    await seek;
    expect(platform.seeks.last, const Duration(seconds: 20));
  });
  test('the latest seek wins while initialization is pending', () async {
    platform.initGate = Completer();
    final c = player();
    final first = c.seekToTimeMs(20000), last = c.seekToTimeMs(5000);
    platform.initGate!.complete();
    await Future.wait([first, last]);
    expect(platform.seeks.last, const Duration(seconds: 5));
  });
  test('retry renews the video URL and retains position', () async {
    final c = player(
        refresh: () async => VideoMeta(
            vid: 'episode',
            width: 360,
            height: 640,
            vip: false,
            playUrl: 'https://example.invalid/fresh.mp4'));
    await c.seekToTimeMs(12000);
    await c.retry();
    expect(platform.sources.last, 'https://example.invalid/fresh.mp4');
    expect(platform.seeks.last, const Duration(seconds: 12));
  });
  test(
      'failed renewal never starts the expired source again and can be retried',
      () async {
    var failed = true;
    final c = player(refresh: () async {
      if (failed) throw StateError('offline');
      return VideoMeta(
          vid: 'episode',
          width: 360,
          height: 640,
          vip: false,
          playUrl: 'https://example.invalid/new.mp4');
    });
    await c.init();
    await c.retry();
    expect(platform.sources.length, 1);
    expect(c.getPlayStatus(), PlaybackState.error);
    failed = false;
    await c.retry();
    expect(platform.sources.last, endsWith('/new.mp4'));
  });

  group('signed links that expire (APP-12)', () {
    var now = DateTime.utc(2026, 11, 11, 12);
    var renewals = 0;
    String link(String name, Duration validFor) =>
        'https://cdn.example.test/$name.mp4?md5=token&expires='
        '${now.add(validFor).millisecondsSinceEpoch ~/ 1000}';
    late String fresh;

    setUp(() {
      now = DateTime.utc(2026, 11, 11, 12);
      renewals = 0;
      fresh = link('fresh', const Duration(hours: 6));
    });

    VideoController episode(String source) {
      final c = VideoController(
          videoMeta: VideoMeta(vid: 'episode', width: 360, height: 640),
          dramaMeta: null,
          source: source,
          protection: guard,
          now: () => now,
          refreshVideo: () async {
            renewals++;
            return VideoMeta(
                vid: 'episode',
                width: 360,
                height: 640,
                vip: false,
                playUrl: fresh);
          });
      controllers.add(c);
      return c;
    }

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('an expired link is replaced before a player is made from it',
        () async {
      final old = link('old', const Duration(hours: -1));
      final c = episode(old);
      await c.play();
      expect(renewals, 1);
      expect(platform.sources, [fresh]);
      expect(platform.playing, hasLength(1));
    });

    test('a valid link is not renewed', () async {
      final c = episode(link('valid', const Duration(hours: 5)));
      await c.play();
      expect(renewals, 0);
      expect(platform.playing, hasLength(1));
    });

    test('a playback error renews the link by itself, once', () async {
      // expires in the future by the device clock, refused by the CDN
      final refused = link('refused', const Duration(hours: 1));
      platform.failing.add(refused);
      final c = episode(refused);
      await c.play();
      await settle();
      expect(renewals, 1);
      expect(platform.sources, [refused, fresh]);
      expect(platform.playing, hasLength(1));
      expect(c.getPlayStatus(), isNot(PlaybackState.error));
    });

    test('a link that keeps failing is not renewed in a loop', () async {
      final refused = link('refused', const Duration(hours: 1));
      platform.failing
        ..add(refused)
        ..add(fresh);
      final c = episode(refused);
      await c.play();
      await settle();
      expect(renewals, 1);
      expect(platform.sources, [refused, fresh]);
      expect(c.getPlayStatus(), PlaybackState.error);
      // «Повторить» still asks for a new link
      platform.failing.remove(fresh);
      await c.retry();
      expect(renewals, 2);
      expect(platform.playing, hasLength(1));
    });

    test('a preloaded episode whose link failed renews when it is shown',
        () async {
      final refused = link('refused', const Duration(hours: 1));
      platform.failing.add(refused);
      final c = episode(refused);
      // buffered as the next episode, not playing yet: no renewal
      await c.init();
      await settle();
      expect(renewals, 0);
      await c.play();
      await settle();
      expect(renewals, 1);
      expect(platform.playing, hasLength(1));
    });

    test('back after hours: the paused player gets a fresh link, same place',
        () async {
      final c = episode(link('morning', const Duration(hours: 6)));
      await c.play();
      await c.seekToTimeMs(12000);
      c.pause();
      // the app sat in the background for seven hours
      now = now.add(const Duration(hours: 7));
      fresh = link('evening', const Duration(hours: 6));
      await c.play();
      await settle();
      expect(renewals, 1);
      expect(platform.sources.last, fresh);
      expect(platform.seeks.last, const Duration(seconds: 12));
      expect(platform.playing, hasLength(1));
    });
  });
}
