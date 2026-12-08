import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/language_setting.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final json = {
    'vid': 'e1',
    'order': 1,
    'play_url':
        'https://api.example.test/functions/v1/hls/e1/master.m3u8?exp=1&sig=x',
    'audio_tracks': [
      {'lang': 'ru', 'hls_lang': 'ru', 'name': 'Русский', 'default': true},
      {
        'lang': 'original',
        'hls_lang': 'zh',
        'name': 'Оригинал',
        'default': false
      },
    ],
    'subtitles': [
      {
        'lang': 'ru',
        'name': 'Русский',
        'url': 'https://api.example.test/sub-ru.vtt'
      },
    ],
  };

  test('VideoMeta reads audio_tracks and subtitles', () {
    final meta = VideoMeta.fromJson(json);
    expect(meta.audioTracks.map((t) => t.lang), ['ru', 'original']);
    expect(meta.audioTracks.first.isDefault, isTrue);
    expect(meta.audioTracks.last.hlsLang, 'zh');
    expect(meta.subtitles.single.url, endsWith('sub-ru.vtt'));
    // round trip keeps the new fields
    expect(VideoMeta.fromJson(meta.toJson()), meta);
  });

  test('episodes without the new fields have no tracks', () {
    final meta = VideoMeta.fromJson({'vid': 'e2', 'audio_tracks': null});
    expect(meta.audioTracks, isEmpty);
    expect(meta.subtitles, isEmpty);
  });

  test('defaults to ru with subtitles on, and picks chosen language', () async {
    SharedPreferences.setMockInitialValues({});
    final service = MediaLanguageService();
    await service.load();
    final tracks = VideoMeta.fromJson(json).audioTracks;

    expect(service.audioLang, 'ru');
    expect(service.subtitlesOn, isTrue);
    expect(service.pick(tracks)?.lang, 'ru');

    await service.setAudioLang('original');
    expect(service.pick(tracks)?.lang, 'original');
    await service.setAudioLang('en'); // not in this episode
    expect(service.pick(tracks)?.lang, 'ru');
    expect(service.pick(const []), isNull);

    await service.setSubtitlesOn(false);
    final again = MediaLanguageService();
    await again.load();
    expect(again.audioLang, 'en');
    expect(again.subtitlesOn, isFalse);
  });

  test('syncs per-account language with DB and isolates accounts', () async {
    SharedPreferences.setMockInitialValues({});
    final remoteDb = <String, Map<String, dynamic>>{
      'user-1': {'lang': 'ru', 'subtitles_on': true},
      'user-2': {'lang': 'ru', 'subtitles_on': true},
    };
    String? activeUser;

    MediaLanguageService makeService() => MediaLanguageService(
          fetchRemote: () async => remoteDb[activeUser],
          saveRemote: ({lang, subtitlesOn}) async {
            final row = remoteDb[activeUser!]!;
            if (lang != null) row['lang'] = lang;
            if (subtitlesOn != null) row['subtitles_on'] = subtitlesOn;
          },
        );

    final s1 = makeService();
    activeUser = 'user-1';
    await s1.syncForAccount(owner: 'user-1');
    expect(s1.audioLang, 'ru');
    expect(s1.subtitlesOn, isTrue);

    await s1.setAudioLang('en');
    await Future<void>.delayed(Duration.zero);
    expect(remoteDb['user-1']?['lang'], 'en');

    // Switching to another account loads that account's own default ('ru')
    activeUser = 'user-2';
    await s1.syncForAccount(owner: 'user-2');
    expect(s1.audioLang, 'ru');
    expect(s1.subtitlesOn, isTrue);

    // Fresh app launch on another device for user-1 restores 'en' from DB
    SharedPreferences.setMockInitialValues({});
    activeUser = 'user-1';
    final s2 = makeService();
    await s2.syncForAccount(owner: 'user-1');
    expect(s2.audioLang, 'en');
    expect(s2.subtitlesOn, isTrue);
  });

  testWidgets('CC button toggles subtitles for every episode', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await mediaLanguage.syncForAccount(owner: null, force: true);
    expect(mediaLanguage.subtitlesOn, isTrue);

    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: SubtitlesButton(size: 44, fontSize: 12)),
    ));
    expect(find.byIcon(Icons.closed_caption), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitles-button')));
    await tester.pump();
    expect(mediaLanguage.subtitlesOn, isFalse);
    expect(find.byIcon(Icons.closed_caption_off_outlined), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitles-button')));
    await tester.pump();
    expect(mediaLanguage.subtitlesOn, isTrue);
    expect(find.byIcon(Icons.closed_caption), findsOneWidget);
  });
}
