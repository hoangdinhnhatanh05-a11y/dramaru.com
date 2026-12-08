import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/player_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'screen_protection_test.dart' show RecordingPlayer;

class _TrackingPlayer extends RecordingPlayer {
  final disposed = <int>[];

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    await super.dispose(playerId);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const protectionChannel = MethodChannel('dramaru/screen_protection');
  late _TrackingPlayer platform;
  final pools = <PlayerController>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'https://feedhandoff.example.test',
        publishableKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage()));
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(protectionChannel, (_) async => false);
    await screenProtection.initialize();
  });

  tearDownAll(() async {
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(protectionChannel, null);
    await Supabase.instance.dispose();
  });

  setUp(() async {
    platform = _TrackingPlayer();
    VideoPlayerPlatform.instance = platform;
  });

  tearDown(() async {
    for (final p in pools) {
      p.dispose();
    }
    pools.clear();
    await Future<void>.delayed(Duration.zero);
  });

  DramaItem makeItem(String vid, int order, {bool vip = false, String? url}) {
    return DramaItem(VideoMeta(
      vid: vid,
      order: order,
      vip: vip,
      playUrl: url ?? (vip ? null : 'https://example.invalid/$vid.mp4'),
      width: 360,
      height: 640,
    ));
  }

  PlayerController makePool({
    bool Function()? canPlay,
    void Function(VideoController)? onReturned,
  }) {
    final p = PlayerController(canPlay: canPlay, onReturned: onReturned);
    pools.add(p);
    return p;
  }

  test('lend and adopt reuse the native player without recreating it',
      () async {
    final feedPool = makePool(canPlay: () => true);
    feedPool.addVideos([
      makeItem('ep0', 1),
      makeItem('ep1', 1),
      makeItem('ep2', 1),
    ]);
    feedPool.focusOn(0);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final c0 = feedPool.getVideoControllerByIndex(0)!;
    expect(c0.canHandOff, isTrue);
    final createsBefore = platform.creates.length;

    expect(feedPool.lend(c0), isTrue);

    final seriesPool = makePool(canPlay: () => true);
    seriesPool.adopt(c0);
    seriesPool.addVideos([
      makeItem('ep0', 1),
      makeItem('s_ep2', 2),
      makeItem('s_ep3', 3),
    ]);

    expect(identical(seriesPool.getVideoControllerByIndex(0), c0), isTrue);
    seriesPool.setCurVideoVidByIndex(0);
    await c0.play();
    await Future<void>.delayed(Duration.zero);

    expect(platform.creates.length, createsBefore);
    expect(platform.playing, contains(1));
  });

  test('lender skips the lent controller on pause, release, focus and clear',
      () async {
    final feedPool = makePool(canPlay: () => true);
    feedPool.addVideos([
      makeItem('ep0', 1),
      makeItem('ep1', 1),
      makeItem('ep2', 1),
    ]);
    feedPool.focusOn(0);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final c0 = feedPool.getVideoControllerByIndex(0)!;
    expect(feedPool.lend(c0), isTrue);

    final seriesPool = makePool(canPlay: () => true);
    seriesPool.adopt(c0);
    seriesPool.addVideos([makeItem('ep0', 1)]);
    seriesPool.setCurVideoVidByIndex(0);
    await c0.play();
    expect(platform.playing, contains(1));

    feedPool.pauseAll();
    feedPool.releaseAllExcept(null);
    feedPool.focusOn(2);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(platform.disposed, isNot(contains(1)));
    expect(platform.playing, contains(1));

    feedPool.clearVideos();
    await Future<void>.delayed(Duration.zero);
    expect(platform.disposed, isNot(contains(1)));
    expect(platform.playing, contains(1));
  });

  test('takeBack restores settings and calls onReturned', () async {
    VideoController? returned;
    var feedAllowed = false;
    final feedPool = makePool(
      canPlay: () => feedAllowed,
      onReturned: (c) => returned = c,
    );
    feedPool.addVideos([makeItem('ep0', 1)]);
    feedPool.setCurVideoVidByIndex(0);
    feedPool.focusOn(0);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final c0 = feedPool.getVideoControllerByIndex(0)!;
    var feedOpenCalled = false;
    c0.onFeedOpen = () => feedOpenCalled = true;
    await c0.setLooping(true);
    await c0.setPlaybackSpeed(PlaySpeed.NORMAL);

    expect(feedPool.lend(c0), isTrue);
    expect(c0.onFeedOpen, isNull);

    final seriesPool = makePool(canPlay: () => true);
    seriesPool.adopt(c0);
    seriesPool.addVideos([makeItem('ep0', 1)]);
    seriesPool.setCurVideoVidByIndex(0);
    await c0.setLooping(false);
    await c0.setPlaybackSpeed(PlaySpeed.FAST);
    c0.onCompleted = () {};

    seriesPool.dispose();
    await Future<void>.delayed(Duration.zero);

    expect(platform.disposed, isNot(contains(1)));
    expect(returned, same(c0));
    expect(c0.looping, isTrue);
    expect(c0.speed, PlaySpeed.NORMAL);
    expect(c0.onCompleted, isNull);
    expect(c0.onFeedOpen, isNotNull);
    c0.markFeedOpen();
    expect(feedOpenCalled, isTrue);

    // canPlay reflects the feed rule again
    expect(c0.canPlay?.call(), isFalse);
    feedAllowed = true;
    expect(c0.canPlay?.call(), isTrue);
  });

  test('orphaned loan is disposed when returned after lender cleared',
      () async {
    final feedPool = makePool(canPlay: () => true);
    feedPool.addVideos([makeItem('ep0', 1)]);
    feedPool.focusOn(0);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final c0 = feedPool.getVideoControllerByIndex(0)!;
    expect(feedPool.lend(c0), isTrue);

    final seriesPool = makePool(canPlay: () => true);
    seriesPool.adopt(c0);
    seriesPool.addVideos([makeItem('ep0', 1)]);

    feedPool.clearVideos();
    await Future<void>.delayed(Duration.zero);
    expect(platform.disposed, isNot(contains(1)));

    seriesPool.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(platform.disposed, contains(1));
  });

  test('lend is refused for uninitialized, vip, already lent, or foreign owner',
      () async {
    final feedPool = makePool(canPlay: () => true);
    final otherPool = makePool(canPlay: () => true);
    feedPool.addVideos([
      makeItem('pending', 1),
      makeItem('locked', 2, vip: true),
      makeItem('ready', 3),
    ]);

    final pending = feedPool.getVideoControllerByIndex(0)!;
    final locked = feedPool.getVideoControllerByIndex(1)!;
    final ready = feedPool.getVideoControllerByIndex(2)!;

    // Pending initialization
    final gate = Completer<void>();
    platform.initGate = gate;
    unawaited(pending.init());
    await Future<void>.delayed(Duration.zero);
    expect(feedPool.lend(pending), isFalse);
    platform.initGate = null;
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // VIP / no source
    expect(feedPool.lend(locked), isFalse);

    // Ready: foreign owner refused, true owner succeeds once, double lend refused
    await ready.init();
    expect(otherPool.lend(ready), isFalse);
    expect(feedPool.lend(ready), isTrue);
    expect(feedPool.lend(ready), isFalse);
  });
}
