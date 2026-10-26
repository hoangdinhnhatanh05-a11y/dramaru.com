import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/widgets/screen_protection_boundary.dart';

class RecordingPlayer extends VideoPlayerPlatform {
  final events = <int, StreamController<VideoEvent>>{};
  final playing = <int>{};
  final creates = <int>[];
  Completer<void>? initGate;
  Completer<void>? playGate;
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = events.length + 1;
    final stream = events[id] = StreamController<VideoEvent>();
    creates.add(id);
    unawaited(() async {
      await initGate?.future;
      stream.add(VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(360, 640)));
    }());
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;
  @override
  Future<void> play(int playerId) async {
    await playGate?.future;
    playing.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    playing.remove(playerId);
  }

  @override
  Future<void> dispose(int playerId) async {
    playing.remove(playerId);
    await events[playerId]?.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('screen-protection-test');
  late ScreenProtectionService guard;
  late RecordingPlayer platform;
  final controllers = <VideoController>[];
  setUp(() {
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => false);
    guard = ScreenProtectionService(channel: channel);
    platform = RecordingPlayer();
    VideoPlayerPlatform.instance = platform;
  });
  tearDown(() async {
    for (final controller in controllers) {
      controller.dispose();
    }
    controllers.clear();
    await Future<void>.delayed(Duration.zero);
    guard.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> capture(bool value) async {
    final done = Completer<void>();
    binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall('captureChanged', value)),
        (_) => done.complete());
    await done.future;
  }

  VideoController player() {
    final controller = VideoController(
        videoMeta: VideoMeta(vid: 'test', width: 360, height: 640),
        dramaMeta: null,
        source: 'https://example.test/video.mp4',
        protection: guard);
    controllers.add(controller);
    return controller;
  }

  test('blocks before the native status is available, including cold capture',
      () async {
    expect(guard.blocked, isTrue);
    await player().play();
    expect(platform.creates, isEmpty);
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => true);
    await guard.initialize();
    expect(guard.value, ScreenProtectionStatus.captured);
    await player().play();
    expect(platform.creates, isEmpty);
  });

  test('a late initial snapshot cannot undo a newer capture event', () async {
    final snapshot = Completer<bool>();
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) => snapshot.future);
    final init = guard.initialize();
    await Future<void>.delayed(Duration.zero);
    await capture(true);
    snapshot.complete(false);
    await init;
    expect(guard.value, ScreenProtectionStatus.captured);
  });

  test('missing native protection fails closed and can be retried', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (_) async => throw PlatformException(code: 'PROTECTION_UNAVAILABLE'));
    await guard.initialize();
    expect(guard.blocked, isTrue);
    expect(guard.value, ScreenProtectionStatus.unavailable);
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => false);
    await guard.initialize();
    expect(guard.blocked, isFalse);
  });

  test('older Android is reported as unsupported without banning screenshots',
      () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async =>
            throw PlatformException(code: 'UNSUPPORTED_ANDROID_VERSION'));
    await guard.initialize();
    expect(guard.value, ScreenProtectionStatus.unsupported);
    expect(guard.blocked, isFalse);
  });

  test('capture pauses every active player and blocks new playback', () async {
    await guard.initialize();
    final first = player();
    final second = player();
    await first.play();
    await second.play();
    expect(platform.playing.length, 2);
    await capture(true);
    await Future<void>.delayed(Duration.zero);
    expect(platform.playing, isEmpty);
    await first.play();
    await player().play();
    expect(platform.playing, isEmpty);
    expect(platform.creates.length, 2);
    await capture(false);
    expect(platform.playing, isEmpty,
        reason: 'capture ending does not autoplay hidden routes');
    await first.play();
    expect(platform.playing.length, 1);
  });

  test('capture during video initialization never starts playback', () async {
    await guard.initialize();
    platform.initGate = Completer<void>();
    final playback = player().play();
    await Future<void>.delayed(Duration.zero);
    await capture(true);
    platform.initGate!.complete();
    await playback;
    expect(platform.playing, isEmpty);
  });

  test('capture during an in-flight native play call stops it on completion',
      () async {
    await guard.initialize();
    final controller = player();
    await controller.init();
    platform.playGate = Completer<void>();
    final playback = controller.play();
    await Future<void>.delayed(Duration.zero);
    await capture(true);
    platform.playGate!.complete();
    await playback;
    expect(platform.playing, isEmpty);
  });

  testWidgets('all protected route content is removed from paint and semantics',
      (tester) async {
    final uiGuard = ScreenProtectionService(channel: channel);
    await uiGuard.initialize();
    await tester.pumpWidget(MaterialApp(
        locale: appLocale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: ScreenProtectionBoundary(
            service: uiGuard,
            child: const Scaffold(body: Text('private film content')))));
    expect(find.text('private film content'), findsOneWidget);
    await capture(true);
    await tester.pump();
    expect(find.text('private film content'), findsNothing);
    expect(find.text(lookupAppLocalizations(appLocale).captureBlockedTitle),
        findsOneWidget);
    await capture(false);
    await tester.pump();
    expect(find.text('private film content'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    uiGuard.dispose();
  });
}
