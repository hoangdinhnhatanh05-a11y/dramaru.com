import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'screen_protection_test.dart' show RecordingPlayer;

class RecoveryPlayer extends RecordingPlayer {
  final seeks = <Duration>[];
  final sources = <String?>[];
  @override
  Future<void> seekTo(int id, Duration position) async {
    seeks.add(position);
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) {
    sources.add(options.dataSource.uri);
    return super.createWithOptions(options);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('playback-recovery');
  late ScreenProtectionService guard;
  late RecoveryPlayer platform;
  final controllers = <VideoController>[];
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
  VideoController player({Future<VideoMeta> Function()? refresh}) {
    final c = VideoController(
        videoMeta: VideoMeta(vid: 'episode', width: 360, height: 640),
        dramaMeta: null,
        source: 'https://example.invalid/expired.mp4',
        protection: guard,
        refreshVideo: refresh);
    controllers.add(c);
    return c;
  }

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
}
