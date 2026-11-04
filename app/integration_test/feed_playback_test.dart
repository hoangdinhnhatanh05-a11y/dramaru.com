// Offline regression coverage for rapid feed navigation on iOS and Android.
// Run with PLAYBACK_TEST_MEDIA_URL to also exercise the native video plugin.
// Serve an MP4/AAC fixture with HTTP byte-range support (required by iOS).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/playback_scope.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/feed.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/drama_leading.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../test/screen_protection_test.dart' show RecordingPlayer;
import 'helpers.dart' show pumpUntil;

class _FeedPlayer extends RecordingPlayer {
  final volumes = <int, double>{};
  @override
  Future<void> setVolume(int id, double volume) async => volumes[id] = volume;
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Colors.black);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const media = String.fromEnvironment('PLAYBACK_TEST_MEDIA_URL');
  late HttpServer covers;
  late VideoPlayerPlatform native;
  late _FeedPlayer platform;
  late ValueNotifier<bool> active;
  late GlobalKey<NavigatorState> nav;
  Completer<void>? feedGate;
  Completer<void>? retryGate;

  Map<String, dynamic> video(String id) => {
        'vid': 'episode-$id',
        'order': 1,
        'vip': false,
        'width': 360,
        'height': 640,
        'display_type': 1,
        'cover_url': 'http://127.0.0.1:${covers.port}/cover.png',
        'play_url':
            media.isNotEmpty ? media : 'https://video.example.test/$id.mp4',
      };

  setUpAll(() async {
    native = VideoPlayerPlatform.instance;
    final cover = await rootBundle.load('assets/minidrama/common/fire.png');
    covers = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    covers.listen((request) {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(cover.buffer.asUint8List());
      request.response.close();
    });
    await Supabase.initialize(
        url: 'https://feed.example.test',
        publishableKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage()),
        httpClient: MockClient((request) async {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          Object rows;
          if (request.url.path.endsWith('/get_personal_feed')) {
            await feedGate?.future;
            final excluded = (params['p_exclude'] as List).cast<String>();
            rows = ['a', 'b', 'c', 'd']
                .where((id) => !excluded.contains(id))
                .map((id) => {
                      'drama_meta': {
                        'drama_id': id,
                        'drama_title': 'Film $id',
                        'drama_length': 1,
                        'age_rating': 16
                      },
                      'video_meta': video(id),
                    })
                .toList();
          } else if (request.url.path.endsWith('/get_drama_list')) {
            await retryGate?.future;
            rows = [video(params['p_drama_id'] as String)];
          } else {
            throw StateError('Unexpected API: ${request.url.path}');
          }
          return http.Response(jsonEncode(rows), 200,
              request: request, headers: {'content-type': 'application/json'});
        }));
    screenProtection.value = ScreenProtectionStatus.unsupported;
  });
  tearDownAll(() async {
    await covers.close(force: true);
    await Supabase.instance.dispose();
    VideoPlayerPlatform.instance = native;
  });
  setUp(() {
    feedGate = retryGate = null;
    platform = _FeedPlayer();
    VideoPlayerPlatform.instance = platform;
    active = ValueNotifier(true);
    nav = GlobalKey<NavigatorState>();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  tearDown(() => active.dispose());

  Future<void> open(WidgetTester tester, {bool wait = true}) async {
    await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(375, 812),
        builder: (_, __) => MaterialApp(
              navigatorKey: nav,
              navigatorObservers: [playbackRouteObserver],
              locale: appLocale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('Full player'))),
              home: Scaffold(
                  body: FeedView(active: true, activeListenable: active)),
            )));
    if (wait) {
      await pumpUntil(tester, () => platform.playing.isNotEmpty,
          reason: 'feed playing');
    }
  }

  List<VideoController> controllers(WidgetTester tester) => tester
      .widgetList<VerticalVideoPage>(
          find.byType(VerticalVideoPage, skipOffstage: false))
      .map((w) => w.videoController)
      .toList();
  Future<void> drain(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await drain(tester);
    expect(platform.playing, isEmpty);
    expect(tester.takeException(), isNull);
  }

  testWidgets('tab exit cancels delayed initial feed and native initialization',
      (tester) async {
    feedGate = Completer<void>();
    platform.initGate = Completer<void>();
    await open(tester, wait: false);
    active.value = false;
    feedGate!.complete();
    await pumpUntil(tester, () => platform.creates.isNotEmpty,
        reason: 'preloaded hidden feed');
    platform.initGate!.complete();
    await drain(tester);
    expect(platform.playing, isEmpty);
    active.value = true;
    await pumpUntil(tester, () => platform.playing.length == 1,
        reason: 'returning starts one player');
    active.value = false;
    expect(platform.volumes.values, everyElement(0));
    await close(tester);
  });

  testWidgets('twenty rapid tab toggles and swipes leave no hidden player',
      (tester) async {
    await open(tester);
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    for (var i = 0; i < 20; i++) {
      active.value = true;
      pages.jumpToPage(i % 4);
      await drain(tester);
      expect(platform.playing.length, lessThanOrEqualTo(1));
      active.value = false;
      // No frame/rebuild is required to issue pause/mute on tab exit.
      expect(platform.playing, isEmpty);
      expect(platform.volumes.values, everyElement(0));
      for (final c in controllers(tester)) {
        await c.play();
      }
      expect(platform.playing, isEmpty,
          reason: 'hidden callbacks cannot restart any player');
    }
    await close(tester);
  });

  testWidgets('a delayed retry is cancelled when leaving or swiping away',
      (tester) async {
    await open(tester);
    final current = controllers(tester).first;
    retryGate = Completer<void>();
    final pending = current.retry();
    await drain(tester);
    active.value = false;
    retryGate!.complete();
    await pending;
    expect(platform.playing, isEmpty);
    active.value = true;
    await pumpUntil(tester, () => platform.playing.isNotEmpty,
        reason: 'return to feed');
    retryGate = Completer<void>();
    final nextRetry = current.retry();
    await drain(tester);
    tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(2);
    await drain(tester);
    retryGate!.complete();
    await nextRetry;
    expect(current.getPlayStatus(), isNot(PlaybackState.playing));
    expect(platform.playing.length, lessThanOrEqualTo(1));
    active.value = false;
    await close(tester);
  });

  testWidgets('double open is ignored and a covered feed stays silent',
      (tester) async {
    await open(tester);
    final leading = find.byType(DramaLeading).first;
    final button = tester.widget<FilledButton>(find
        .descendant(of: leading, matching: find.byType(FilledButton))
        .first);
    button.onPressed!();
    button.onPressed!();
    await drain(tester);
    expect(platform.playing, isEmpty);
    nav.currentState!.pop();
    active.value = false;
    await drain(tester);
    expect(nav.currentState!.canPop(), isFalse,
        reason: 'only one route was opened');
    expect(platform.playing, isEmpty,
        reason: 'pop callback cannot resume an inactive tab');
    active.value = true;
    await pumpUntil(tester, () => platform.playing.length == 1,
        reason: 'visible feed resumes');
    nav.currentState!.pushNamed('/other');
    await drain(tester);
    for (final c in controllers(tester)) {
      await c.play();
    }
    expect(platform.playing, isEmpty);
    nav.currentState!.pop();
    await drain(tester);
    active.value = false;
    await close(tester);
  });

  testWidgets('background and late loading cannot restart a hidden tab',
      (tester) async {
    await open(tester);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    // A paused app does not produce frames; inspect the synchronous stop before
    // resuming the scheduler instead of waiting for a frame in the background.
    for (final c in controllers(tester)) {
      await c.play();
    }
    expect(platform.playing, isEmpty);
    active.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    consent.recommendationChanges.value++;
    await drain(tester);
    expect(platform.playing, isEmpty);
    await close(tester);
  });

  testWidgets('native video stops and mutes on repeated tab exit',
      (tester) async {
    VideoPlayerPlatform.instance = native;
    await open(tester, wait: false);
    for (var i = 0; i < 5; i++) {
      active.value = true;
      await pumpUntil(
          tester,
          () => controllers(tester)
              .any((c) => c.getPlayStatus() == PlaybackState.playing),
          reason: 'native playback');
      active.value = false;
      await drain(tester);
      for (final view in tester.widgetList<VideoPlayer>(
          find.byType(VideoPlayer, skipOffstage: false))) {
        expect(view.controller.value.isPlaying, isFalse);
        expect(view.controller.value.volume, 0);
      }
    }
    await close(tester);
  }, skip: media.isEmpty);
}
