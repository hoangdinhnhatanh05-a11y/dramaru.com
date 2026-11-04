// Run on the dedicated dramaru_test emulator. API priority groups and the
// video decoder are simulated; the real feed, Android scrolling and layout run.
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
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/feed.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/vertical_page/vertical_video_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../test/screen_protection_test.dart' show RecordingPlayer;
import 'helpers.dart' show pumpUntil;

class _FeedPlayer extends RecordingPlayer {
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Colors.black);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer covers;
  var catalog = <String>[];
  var failNextGroup = false;
  final requests = <List<String>>[];

  setUpAll(() async {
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
          if (request.url.path != '/rest/v1/rpc/get_personal_feed') {
            throw StateError('Unexpected request: ${request.url.path}');
          }
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final excluded = (params['p_exclude'] as List).cast<String>();
          requests.add(excluded);
          if (excluded.isNotEmpty && failNextGroup) {
            failNextGroup = false;
            throw StateError('Temporary network failure');
          }
          final remaining = catalog.where((id) => !excluded.contains(id));
          final ids = excluded.isEmpty
              ? remaining.take(1)
              : remaining.take(params['p_page_size'] as int);
          final rows = ids
              .map((id) => {
                    'drama_meta': {
                      'drama_id': id,
                      'drama_title': 'Film $id',
                      'drama_length': 1,
                      'age_rating': 16,
                    },
                    'video_meta': {
                      'vid': 'episode-$id',
                      'order': 1,
                      'vip': false,
                      'width': 360,
                      'height': 640,
                      'display_type': 1,
                      'cover_url': 'http://127.0.0.1:${covers.port}/cover.png',
                      'play_url': 'https://video.example.test/$id.mp4',
                    },
                  })
              .toList();
          return http.Response(jsonEncode(rows), 200,
              request: request, headers: {'content-type': 'application/json'});
        }));
    // A deterministic decoder isolates pagination and touch behavior.
    VideoPlayerPlatform.instance = _FeedPlayer();
    screenProtection.value = ScreenProtectionStatus.unsupported;
  });
  tearDownAll(() async {
    await covers.close(force: true);
    await Supabase.instance.dispose();
  });

  Future<void> openFeed(WidgetTester tester, List<String> titles) async {
    catalog = titles;
    requests.clear();
    await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(375, 812),
        builder: (_, __) => MaterialApp(
            locale: appLocale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: FeedView(active: true)))));
    await pumpUntil(tester, () => find.byType(PageView).evaluate().isNotEmpty,
        reason: 'feed loaded');
  }

  int count(WidgetTester tester) => tester
      .widget<PageView>(find.byType(PageView))
      .childrenDelegate
      .estimatedChildCount!;
  int page(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!.page!.round();
  Future<void> swipe(WidgetTester tester, double direction) async {
    final rect = tester.getRect(find.byType(PageView));
    await tester.flingFrom(
        rect.center, Offset(0, rect.height * .55 * direction), 1600);
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> closeFeed(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  }

  testWidgets('swipe all four films, reset from last page and keep playback',
      (tester) async {
    await openFeed(tester, ['new', 'watched', 'finished', 'skipped']);
    expect(count(tester), 4);
    for (var index = 1; index < 4; index++) {
      await swipe(tester, -1);
      await pumpUntil(tester, () => page(tester) == index,
          reason: 'swipe to film $index');
      final visible = tester.widget<VerticalVideoPage>(find.byWidgetPredicate(
          (widget) =>
              widget is VerticalVideoPage &&
              widget.videoController.dramaMeta!.dramaId == catalog[index]));
      expect(visible.videoController.dramaMeta!.dramaId, catalog[index]);
      await pumpUntil(
          tester,
          () =>
              visible.videoController.getPlayStatus() == PlaybackState.playing,
          reason: 'current film plays');
    }
    // A recommendation/account reset at a nonzero page must not retain the
    // old scroll offset or disposed video/episode-list controllers.
    catalog = ['replacement', 'second'];
    consent.recommendationChanges.value++;
    await pumpUntil(
        tester,
        () =>
            find.byType(PageView).evaluate().isNotEmpty &&
            count(tester) == 2 &&
            page(tester) == 0,
        reason: 'reset at first film');
    await swipe(tester, -1);
    expect(page(tester), 1);
    await closeFeed(tester);
  });

  testWidgets('one-film catalog can pull to refresh when more films arrive',
      (tester) async {
    await openFeed(tester, ['only']);
    expect(count(tester), 1);
    catalog = ['only', 'added-1', 'added-2', 'added-3'];
    await swipe(tester, 1);
    await pumpUntil(tester, () => count(tester) == 4,
        reason: 'pull refresh adds films to singleton catalog');
    await swipe(tester, -1);
    expect(page(tester), 1);
    await closeFeed(tester);
  });

  testWidgets(
      'swipe retries a short first page after temporary network failure',
      (tester) async {
    failNextGroup = true;
    await openFeed(tester, ['first', 'second', 'third', 'fourth']);
    expect(count(tester), 1);
    await swipe(tester, -1);
    await pumpUntil(tester, () => count(tester) == 4,
        reason: 'upward swipe retries from a single film');
    // A fast response may make page 1 reachable during the retrying gesture.
    if (page(tester) == 0) await swipe(tester, -1);
    expect(page(tester), greaterThan(0));
    await closeFeed(tester);
  });
}
