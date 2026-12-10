import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/playback_settings_service.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_item_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/player_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/vertical_player.dart';
import 'package:phim_ngan_ai/src/widgets/episode_end_setting_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'screen_protection_test.dart' show RecordingPlayer;

class _ControllablePlayer extends RecordingPlayer {
  final loopingByPlayer = <int, bool>{};
  final seeks = <int, List<Duration>>{};

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    loopingByPlayer[playerId] = looping;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    (seeks[playerId] ??= []).add(position);
  }

  @override
  Widget buildView(int playerId) => const SizedBox.expand();

  void emitCompleted(int playerId) {
    events[playerId]?.add(VideoEvent(eventType: VideoEventType.completed));
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const protectionChannel = MethodChannel('dramaru/screen_protection');
  late _ControllablePlayer platform;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(protectionChannel, (_) async => false);
    await screenProtection.initialize();
    await Supabase.initialize(
      url: 'https://playback-settings.example.test',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        return http.Response(jsonEncode(false), 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
  });

  tearDownAll(() async {
    debugReaderModeOverride = null;
    await Supabase.instance.dispose();
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(protectionChannel, null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugReaderModeOverride = false;
    await playbackSettings.syncForAccount(owner: null, force: true);
    platform = _ControllablePlayer();
    VideoPlayerPlatform.instance = platform;
  });

  tearDown(() {
    debugReaderModeOverride = null;
  });

  test('PlaybackSettingsService defaults to next, persists, and isolates accounts',
      () async {
    final s1 = PlaybackSettingsService();
    await s1.load();
    expect(s1.action, EpisodeEndAction.next);
    expect(s1.replayOnEnd, isFalse);

    await s1.setAction(EpisodeEndAction.replay);
    expect(s1.action, EpisodeEndAction.replay);
    expect(s1.replayOnEnd, isTrue);

    // Persists across fresh instances
    final s2 = PlaybackSettingsService();
    await s2.load();
    expect(s2.action, EpisodeEndAction.replay);

    // Account falls back to guest if unset, then isolates its own choice
    await s2.syncForAccount(owner: 'user-a');
    expect(s2.action, EpisodeEndAction.replay);
    await s2.setAction(EpisodeEndAction.next);
    expect(s2.action, EpisodeEndAction.next);

    // Another account has its own key (falls back to guest = replay)
    await s2.syncForAccount(owner: 'user-b');
    expect(s2.action, EpisodeEndAction.replay);

    // Returning to user-a restores user-a's saved preference
    await s2.syncForAccount(owner: 'user-a');
    expect(s2.action, EpisodeEndAction.next);

    // Switching back to guest keeps guest's saved preference
    await s2.syncForAccount(owner: null);
    expect(s2.action, EpisodeEndAction.replay);
  });

  testWidgets('showEpisodeEndSettingSheet displays options and updates setting',
      (tester) async {
    final l10n = lookupAppLocalizations(appLocale);
    expect(playbackSettings.action, EpisodeEndAction.next);

    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const Key('open-sheet'),
            onPressed: () => showEpisodeEndSettingSheet(context),
            child: const Text('Open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.byKey(const Key('open-sheet')));
    await tester.pumpAndSettle();

    expect(find.text(l10n.episodeEndSettingTitle), findsOneWidget);
    expect(find.text(l10n.episodeEndNext), findsOneWidget);
    expect(find.text(l10n.episodeEndReplay), findsOneWidget);

    // Check icon is on "Следующая серия" by default
    expect(
      find.descendant(
        of: find.byKey(const Key('episode-end-next')),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('episode-end-replay')),
        matching: find.byIcon(Icons.check),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('episode-end-replay')));
    await tester.pumpAndSettle();

    expect(playbackSettings.action, EpisodeEndAction.replay);
    expect(playbackSettings.replayOnEnd, isTrue);
  });

  test('VideoController URL helper appends &lang= on /master.m3u8 only', () {
    const hlsUrl =
        'https://api.example.test/functions/v1/hls/e1/master.m3u8?exp=123&sig=abc';
    final withLang = VideoController.sourceWithPreferredLang(hlsUrl, 'ru');
    final parsed = Uri.parse(withLang);
    expect(parsed.path, endsWith('/master.m3u8'));
    expect(parsed.queryParameters['exp'], '123');
    expect(parsed.queryParameters['sig'], 'abc');
    expect(parsed.queryParameters['lang'], 'ru');
    expect(withLang, contains('&lang=ru'));

    const mp4Url = 'https://cdn.example.test/ep1.mp4?md5=xyz&expires=999';
    expect(VideoController.sourceWithPreferredLang(mp4Url, 'ru'), mp4Url);
  });

  group('VerticalPlayer auto-advance locked episode callback', () {
    Future<(PlayerController, List<int>)> mountPlayer(
      WidgetTester tester, {
      required EpisodeEndAction mode,
      required bool reader,
    }) async {
      debugReaderModeOverride = reader;
      await playbackSettings.setAction(mode);

      final dramaMeta = DramaMeta.fromJson({
        'drama_id': 'd-auto',
        'drama_title': 'Auto Drama',
        'drama_length': 2,
        'age_rating': 16,
      });
      final service = DramaService(dramaId: 'd-auto');
      service.dramaList.addAll([
        DramaItem(VideoMeta(
          vid: 'ep1',
          order: 1,
          vip: false,
          playUrl: 'https://cdn.example.test/ep1.mp4',
          width: 360,
          height: 640,
          duration: 30,
        )),
        DramaItem(VideoMeta(
          vid: 'ep2',
          order: 2,
          vip: true,
          playUrl: null,
          width: 360,
          height: 640,
          duration: 30,
        )),
      ]);
      final pool = PlayerController(canPlay: () => true);
      final lockedPrompts = <int>[];

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        pool.dispose();
        service.dispose();
      });

      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(375, 812),
        builder: (_, __) => MaterialApp(
          locale: appLocale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: VerticalPlayer(
              playerController: pool,
              dramaService: service,
              defaultOrder: 1,
              dramaMeta: dramaMeta,
              doUnlock: ([_]) async {},
              unlockEpisode: (_, __) async {},
              openVip: () async {},
              onFinished: () {},
              onPlaybackResumed: () {},
              onAutoAdvanceLocked: lockedPrompts.add,
            ),
          ),
        ),
      ));

      // Let initState microtask + player init + standby timer settle
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return (pool, lockedPrompts);
    }

    testWidgets(
        'fires onAutoAdvanceLocked(2) when ep1 completes in next mode onto locked ep2',
        (tester) async {
      final (pool, lockedPrompts) = await mountPlayer(
        tester,
        mode: EpisodeEndAction.next,
        reader: false,
      );

      expect(platform.loopingByPlayer[1], isFalse);
      expect(lockedPrompts, isEmpty);

      platform.emitCompleted(1);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(lockedPrompts, [2]);
      expect(pool.getCurrentVideoController()?.videoMeta.order, 2);
    });

    testWidgets(
        'loops/replays ep1 and does not fire onAutoAdvanceLocked in replay mode',
        (tester) async {
      final (pool, lockedPrompts) = await mountPlayer(
        tester,
        mode: EpisodeEndAction.replay,
        reader: false,
      );

      expect(platform.loopingByPlayer[1], isTrue);

      // Even if completed event fires, replay mode never advances or prompts
      platform.emitCompleted(1);
      // Also invoke callback directly to confirm replay guard
      pool.getVideoControllerByIndex(0)!.onCompleted?.call();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(lockedPrompts, isEmpty);
      expect(pool.getCurrentVideoController()?.videoMeta.order, 1);
      expect(platform.seeks[1], contains(Duration.zero));

      await pool.getCurrentVideoController()?.pause();
      await tester.pump();
    });

    testWidgets(
        'does not fire onAutoAdvanceLocked when debugReaderModeOverride is true',
        (tester) async {
      final (pool, lockedPrompts) = await mountPlayer(
        tester,
        mode: EpisodeEndAction.next,
        reader: true,
      );

      platform.emitCompleted(1);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(lockedPrompts, isEmpty);
      expect(pool.getCurrentVideoController()?.videoMeta.order, 2);
    });

    testWidgets(
        'manual swipe to locked ep2 does not fire onAutoAdvanceLocked',
        (tester) async {
      final (pool, lockedPrompts) = await mountPlayer(
        tester,
        mode: EpisodeEndAction.next,
        reader: false,
      );

      await tester.drag(find.byType(PageView), const Offset(0, -600));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(pool.getCurrentVideoController()?.videoMeta.order, 2);
      expect(lockedPrompts, isEmpty);
    });
  });
}
