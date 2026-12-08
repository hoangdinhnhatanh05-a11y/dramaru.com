import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/player_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'screen_protection_test.dart' show RecordingPlayer;

class _PositionPlayer extends RecordingPlayer {
  Duration currentPosition = Duration.zero;
  final disposed = <int>[];

  @override
  Future<Duration> getPosition(int playerId) async => currentPosition;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    await super.dispose(playerId);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('feed-playback-perf');
  late ScreenProtectionService guard;
  late _PositionPlayer platform;
  final controllers = <VideoController>[];
  final pools = <PlayerController>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'https://feedperf.example.test',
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
    platform = _PositionPlayer();
    VideoPlayerPlatform.instance = platform;
  });

  tearDown(() async {
    for (final p in pools) {
      p.dispose();
    }
    pools.clear();
    for (final c in controllers) {
      c.dispose();
    }
    controllers.clear();
    await Future<void>.delayed(Duration.zero);
    guard.dispose();
  });

  VideoController makeController({String vid = 'ep1'}) {
    final c = VideoController(
        videoMeta: VideoMeta(vid: vid, width: 360, height: 640),
        dramaMeta: null,
        source: 'https://example.invalid/$vid.mp4',
        protection: guard);
    controllers.add(c);
    return c;
  }

  test('position ticks notify progress without rebuilding coarse listeners',
      () async {
    final c = makeController();
    await c.play();
    platform.currentPosition = const Duration(milliseconds: 300);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(c.didRenderFrame, isTrue);

    var coarseNotifications = 0;
    var tickNotifications = 0;
    c.addListener(() => coarseNotifications++);
    c.progress.addListener(() => tickNotifications++);

    platform.currentPosition = const Duration(milliseconds: 900);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(tickNotifications, greaterThanOrEqualTo(1));
    expect(coarseNotifications, 0);

    c.pause();
    await Future<void>.delayed(Duration.zero);
    expect(coarseNotifications, greaterThanOrEqualTo(1));
  });

  test(
      'didRenderFrame waits for first frame, resets on release, immediate on resume',
      () async {
    final c = makeController(vid: 'ep-fresh');
    await c.init();
    expect(c.didVideoReady, isTrue);
    expect(c.didRenderFrame, isFalse);

    platform.currentPosition = const Duration(milliseconds: 250);
    await c.play();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(c.didRenderFrame, isTrue);

    await c.release();
    expect(c.didRenderFrame, isFalse);

    final resumed = makeController(vid: 'ep-resume');
    await resumed.setStartTimeMs(20000);
    await resumed.init();
    expect(resumed.didRenderFrame, isTrue);
  });

  test(
      'focusOn preloads next and previous episodes after standby delay and releases far ones',
      () async {
    final pool = PlayerController();
    pools.add(pool);
    pool.addVideos([
      for (var i = 0; i < 5; i++)
        DramaItem(VideoMeta(
          vid: 'ep$i',
          order: i + 1,
          vip: false,
          playUrl: 'https://example.invalid/ep$i.mp4',
          width: 360,
          height: 640,
        )),
    ]);

    final gate = Completer<void>();
    platform.initGate = gate;
    pool.focusOn(0);
    await Future<void>.delayed(Duration.zero);
    expect(platform.creates, hasLength(1));

    platform.initGate = null;
    gate.complete();
    // Debounce avoids neighbor preloads during rapid flings.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(platform.creates, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(platform.creates, hasLength(2));

    pool.focusOn(3);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(platform.disposed, containsAll([1, 2]));
    expect(platform.creates, hasLength(3));
    await Future<void>.delayed(const Duration(milliseconds: 140));
    // Warms ep4 (next) and ep2 (previous) after ep3 finishes.
    expect(platform.creates, hasLength(5));

    pool.releaseAllExcept(pool.getVideoControllerByIndex(3));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(platform.disposed, containsAll([4, 5]));
    expect(platform.disposed, isNot(contains(3)));
  });

  test('like state on VideoController survives release', () async {
    final c = makeController(vid: 'ep-like');
    expect(c.likedLocally, isFalse);
    expect(c.likeCount, isNull);

    c.likedLocally = true;
    c.likeCount = 5;
    await c.init();
    await c.release();
    expect(c.likedLocally, isTrue);
    expect(c.likeCount, 5);
  });
}
