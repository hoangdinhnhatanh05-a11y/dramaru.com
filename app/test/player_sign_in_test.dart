import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/start_gate.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/playback_scope.dart';
import 'package:phim_ngan_ai/src/service/progress_sync.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_player.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'screen_protection_test.dart' show RecordingPlayer;

class _SourcePlayer extends RecordingPlayer {
  final sources = <String?>[];
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) {
    sources.add(options.dataSource.uri);
    return super.createWithOptions(options);
  }

  @override
  Widget buildView(int playerId) => const SizedBox.expand();
}

class _Popped extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      routes.add(route);
}

const _ep2 = 'https://cdn.example.test/d1/2.mp4';

String _token(String sub) {
  String part(Object value) => base64Url.encode(utf8.encode(jsonEncode(value)));
  return '${part({'alg': 'HS256'})}.${part({
        'sub': sub,
        'exp': 4102444800
      })}.sig';
}

String? _subject(http.Request request) {
  final auth = request.headers['Authorization'] ?? '';
  final parts = auth.replaceFirst('Bearer ', '').split('.');
  if (parts.length != 3) return null;
  try {
    final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return claims is Map ? claims['sub'] as String? : null;
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> _session(String id, {required bool member}) => {
      'access_token': _token(id),
      'refresh_token': 'refresh-$id',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': id,
        if (member) 'email': 'viewer@example.test',
        'is_anonymous': !member,
        'aud': 'authenticated',
        'created_at': '2026-11-01T00:00:00Z',
        if (member) 'email_confirmed_at': '2026-11-01T00:00:00Z',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
      },
    };

// Signing in from a locked episode (APP-7): StartGate keeps the player, which
// reloads the episode list for the new account and stays on that episode.
// Progress from then on belongs to the new account only.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const toast = MethodChannel('PonnamKarthik/fluttertoast');
  const connectivity =
      EventChannel('dev.fluttercommunity.plus/connectivity_status');
  const protection = MethodChannel('dramaru/screen_protection');
  var guests = 0;
  var members = 0;
  // get_drama_list calls, by the account (JWT subject) that made them
  final listCalls = <String?>[];
  final unexpected = <String>[];
  late _SourcePlayer platform;

  bool isMember(String? id) => id != null && id.startsWith('member-');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(toast, (_) async => true);
    binding.defaultBinaryMessenger.setMockStreamHandler(
        connectivity, MockStreamHandler.inline(onListen: (_, __) {}));
    // not being recorded: playback is allowed
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(protection, (_) async => false);
    await screenProtection.initialize();
    debugReaderModeOverride = false;
    await Supabase.initialize(
      url: 'https://player.example.test',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        authFlowType: AuthFlowType.implicit,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        Object? response;
        if (path == '/auth/v1/signup') {
          response = _session('guest-${++guests}', member: false);
        } else if (path == '/auth/v1/verify') {
          response = _session('member-${++members}', member: true);
        } else if (path == '/auth/v1/otp') {
          response = <String, dynamic>{};
        } else if (path.startsWith('/rest/v1/rpc/')) {
          final name = path.substring('/rest/v1/rpc/'.length);
          final owner = _subject(request);
          switch (name) {
            case 'get_drama_list':
              listCalls.add(owner);
              final unlocked = isMember(owner);
              response = [
                {
                  'vid': 'd1-1',
                  'order': 1,
                  'vip': false,
                  'play_url': 'https://cdn.example.test/d1/1.mp4',
                },
                {
                  'vid': 'd1-2',
                  'order': 2,
                  'vip': !unlocked,
                  if (unlocked) 'play_url': _ep2,
                },
              ];
            case 'get_my_wallet':
              response = {'coins': 0, 'is_vip': isMember(owner)};
            case 'get_my_media_language':
              response = {
                'lang': 'ru',
                'subtitles_on': true,
                'registered': isMember(owner),
              };
            case 'get_my_consents':
              response = <Object>[];
            case 'is_favorite':
              response = false;
            default:
              unexpected.add(name);
              response = null;
          }
        } else {
          throw StateError('Unexpected request: $path');
        }
        return http.Response(jsonEncode(response), 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
    account.bindAuth();
    await consent.load();
    await consent.start();
    await progressSync.initialize();
  });

  tearDownAll(() async {
    debugReaderModeOverride = null;
    await Supabase.instance.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(toast, null);
    binding.defaultBinaryMessenger.setMockStreamHandler(connectivity, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(protection, null);
  });

  setUp(() async {
    platform = _SourcePlayer();
    VideoPlayerPlatform.instance = platform;
    listCalls.clear();
    unexpected.clear();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // every test starts as a guest, as after the consent screen
    await Supabase.instance.client.auth.signInAnonymously();
    await account.refreshWallet();
  });

  Future<(GlobalKey<NavigatorState>, _Popped)> openLockedEpisode(
      WidgetTester tester,
      {bool reader = false}) async {
    final navigator = GlobalKey<NavigatorState>();
    final popped = _Popped();
    // the next test's guest must not reach this StartGate
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    await tester.pumpWidget(ScreenUtilInit(
      designSize: const Size(375, 812),
      builder: (_, __) => GlobalLoaderOverlay(
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [playbackRouteObserver, popped],
          locale: appLocale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: Column(children: [
              Text('Home'),
              Expanded(child: StartGate()),
            ]),
          ),
        ),
      ),
    ));
    await tester.pump();
    navigator.currentState!.push(MaterialPageRoute<void>(
      settings: RouteSettings(arguments: {
        'dramaMeta': DramaMeta.fromJson(
            {'drama_id': 'd1', 'drama_title': 'Drama', 'age_rating': 16}),
        'order': 2,
      }),
      builder: (_) => const DramaPlayerView(),
    ));
    await settle(tester);
    expect(
        find.byKey(Key(reader ? 'vip-notice-sign-in' : 'coin-unlock-open')),
        findsOneWidget,
        reason: 'episode 2 is locked for a guest');
    expect(listCalls, [account.userId]);
    return (navigator, popped);
  }

  Future<void> signInFromLockedEpisode(WidgetTester tester,
      {required bool reader}) async {
    debugReaderModeOverride = reader;
    addTearDown(() => debugReaderModeOverride = false);
    final (navigator, popped) = await openLockedEpisode(tester, reader: reader);
    final guest = account.userId;
    expect(isMember(guest), isFalse);

    await tester.tap(find.byKey(
        Key(reader ? 'vip-notice-sign-in' : 'coin-unlock-open')));
    await settle(tester);
    await tester.enterText(
        find.byKey(const Key('account-email')), 'viewer@example.test');
    await tester.tap(find.byKey(const Key('account-submit')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('account-code')), '123456');
    await settle(tester);

    final member = account.userId;
    expect(isMember(member), isTrue);
    expect(tester.takeException(), isNull);
    // only the sign-in sheet closed; the player is the page on screen
    expect(popped.routes, hasLength(1));
    expect(popped.routes.single, isA<ModalBottomSheetRoute<bool>>());
    expect(find.byType(DramaPlayerView), findsOneWidget);
    // reloaded for the new account: episode 2 is now open and loads
    expect(listCalls, [guest, member]);
    expect(find.byKey(const Key('coin-unlock-open')), findsNothing);
    expect(find.byKey(const Key('vip-notice-sign-in')), findsNothing);
    expect(platform.sources, contains(_ep2));

    // the progress written when the player closes goes to the new account
    navigator.currentState!.pop();
    await settle(tester);
    expect(progressSync.queue.owner, member);
    expect(progressSync.queue.pending('d1')?.episode, 2);
    expect(unexpected, isEmpty);
  }

  testWidgets('signing in from a locked episode stays on that episode',
      (tester) => signInFromLockedEpisode(tester, reader: false));

  testWidgets('iOS reader mode: signing in keeps the player too',
      (tester) => signInFromLockedEpisode(tester, reader: true));

  testWidgets('another account change still closes the player',
      (tester) async {
    final (_, popped) = await openLockedEpisode(tester);
    // e.g. signed in on the profile page: nothing of the guest stays open
    await account.verifyLoginCode('viewer@example.test', '123456');
    await settle(tester);
    expect(find.byType(DramaPlayerView), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(popped.routes.single, isA<MaterialPageRoute<void>>());
    // the closing player did not reload anything for the new account
    expect(listCalls, hasLength(1));
  });
}

// The player keeps periodic timers (progress, position), so it never
// settles; a few frames are enough for the mocked requests.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
