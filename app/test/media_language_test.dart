import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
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
      {
        'lang': 'en',
        'name': 'English',
        'url': 'https://api.example.test/sub-en.vtt'
      },
    ],
  };

  test('VideoMeta reads audio_tracks and subtitles', () {
    final meta = VideoMeta.fromJson(json);
    expect(meta.audioTracks.map((t) => t.lang), ['ru', 'original']);
    expect(meta.audioTracks.first.isDefault, isTrue);
    expect(meta.audioTracks.last.hlsLang, 'zh');
    expect(meta.subtitles.map((s) => s.lang), ['ru', 'en']);
    expect(meta.subtitles.first.url, endsWith('sub-ru.vtt'));
    // round trip keeps the new fields
    expect(VideoMeta.fromJson(meta.toJson()), meta);
  });

  test('episodes without the new fields have no tracks', () {
    final meta = VideoMeta.fromJson({'vid': 'e2', 'audio_tracks': null});
    expect(meta.audioTracks, isEmpty);
    expect(meta.subtitles, isEmpty);
  });

  test('defaults to ru/ru and picks audio and subtitle languages separately',
      () async {
    SharedPreferences.setMockInitialValues({});
    final service = MediaLanguageService();
    await service.load();
    final meta = VideoMeta.fromJson(json);
    final tracks = meta.audioTracks;

    expect(service.audioLang, 'ru');
    expect(service.subtitleLang, 'ru');
    expect(service.pick(tracks)?.lang, 'ru');

    await service.setAudioLang('original');
    expect(service.pick(tracks)?.lang, 'original');
    await service.setAudioLang('en'); // not in this episode
    expect(service.pick(tracks)?.lang, 'ru');
    expect(service.pick(const []), isNull);

    await service.setSubtitleLang('en');
    final again = MediaLanguageService();
    await again.load();
    expect(again.audioLang, 'en');
    expect(again.subtitleLang, 'en');
  });

  test('pickSubtitle follows chosen -> audio -> ru -> first and ignores null url',
      () async {
    SharedPreferences.setMockInitialValues({});
    final service = MediaLanguageService();
    await service.load();

    const subs = [
      MediaTrack(lang: 'fr', name: 'Français', url: 'https://a.test/fr.vtt'),
      MediaTrack(lang: 'ru', name: 'Русский', url: 'https://a.test/ru.vtt'),
      MediaTrack(lang: 'en', name: 'English', url: 'https://a.test/en.vtt'),
      MediaTrack(lang: 'de', name: 'Deutsch', url: null),
    ];
    const audioEn = MediaTrack(lang: 'en', name: 'English');
    const audioEs = MediaTrack(lang: 'es', name: 'Español');

    // Chosen subtitle wins over audio language
    await service.setSubtitleLang('fr');
    expect(service.pickSubtitle(subs, audio: audioEn)?.lang, 'fr');

    // Chosen missing (or has null url) -> falls back to audio language
    await service.setSubtitleLang('de');
    expect(service.pickSubtitle(subs, audio: audioEn)?.lang, 'en');

    // Chosen & audio missing -> falls back to defaultLang ('ru')
    expect(service.pickSubtitle(subs, audio: audioEs)?.lang, 'ru');

    // Chosen, audio & 'ru' missing -> falls back to first usable subtitle
    const noRu = [
      MediaTrack(lang: 'de', name: 'Deutsch', url: null),
      MediaTrack(lang: 'fr', name: 'Français', url: 'https://a.test/fr.vtt'),
      MediaTrack(lang: 'ja', name: '日本語', url: 'https://a.test/ja.vtt'),
    ];
    expect(service.pickSubtitle(noRu, audio: audioEs)?.lang, 'fr');

    // Empty or all-null urls -> null
    expect(service.pickSubtitle(const []), isNull);
    expect(
      service.pickSubtitle(const [MediaTrack(lang: 'ru', name: 'Русский')]),
      isNull,
    );
  });

  test('syncs per-account audio and subtitle languages with DB and isolates accounts',
      () async {
    SharedPreferences.setMockInitialValues({});
    final remoteDb = <String, Map<String, dynamic>>{
      'user-1': {'lang': 'ru', 'subtitle_lang': 'ru', 'subtitles_on': true},
      'user-2': {'lang': 'ru', 'subtitle_lang': 'ru', 'subtitles_on': true},
    };
    String? activeUser;

    MediaLanguageService makeService() => MediaLanguageService(
          fetchRemote: () async => remoteDb[activeUser],
          saveRemote: ({lang, subtitleLang}) async {
            final row = remoteDb[activeUser!]!;
            if (lang != null) row['lang'] = lang;
            if (subtitleLang != null) row['subtitle_lang'] = subtitleLang;
          },
        );

    final s1 = makeService();
    activeUser = 'user-1';
    await s1.syncForAccount(owner: 'user-1');
    expect(s1.audioLang, 'ru');
    expect(s1.subtitleLang, 'ru');

    await s1.setAudioLang('original');
    await s1.setSubtitleLang('en');
    await Future<void>.delayed(Duration.zero);
    expect(remoteDb['user-1']?['lang'], 'original');
    expect(remoteDb['user-1']?['subtitle_lang'], 'en');

    // Switching to another account loads that account's own defaults ('ru'/'ru')
    activeUser = 'user-2';
    await s1.syncForAccount(owner: 'user-2');
    expect(s1.audioLang, 'ru');
    expect(s1.subtitleLang, 'ru');

    // Fresh app launch on another device for user-1 restores both from DB
    SharedPreferences.setMockInitialValues({});
    activeUser = 'user-1';
    final s2 = makeService();
    await s2.syncForAccount(owner: 'user-1');
    expect(s2.audioLang, 'original');
    expect(s2.subtitleLang, 'en');
  });

  testWidgets('CC button opens picker via onTap without off toggle',
      (tester) async {
    var tapped = 0;

    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SubtitlesButton(
          size: 44,
          fontSize: 12,
          onTap: () => tapped++,
        ),
      ),
    ));
    expect(find.byIcon(Icons.closed_caption), findsOneWidget);
    expect(find.byIcon(Icons.closed_caption_off_outlined), findsNothing);

    await tester.tap(find.byKey(const Key('subtitles-button')));
    await tester.pump();
    expect(tapped, 1);
    expect(find.byIcon(Icons.closed_caption), findsOneWidget);
  });

  testWidgets(
      'LanguageSetting lets viewer pick audio and subtitle languages separately with no off switch',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await mediaLanguage.syncForAccount(owner: null, force: true);

    final controller = VideoController(
      videoMeta: VideoMeta.fromJson(json),
      dramaMeta: DramaMeta.fromJson({'drama_id': 'd1'}),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        backgroundColor: Colors.black,
        body: LanguageSetting(videoController: controller),
      ),
    ));

    expect(find.byKey(const Key('audio-lang-ru')), findsOneWidget);
    expect(find.byKey(const Key('audio-lang-original')), findsOneWidget);
    expect(find.byKey(const Key('subtitle-lang-ru')), findsOneWidget);
    expect(find.byKey(const Key('subtitle-lang-en')), findsOneWidget);
    expect(find.byKey(const Key('subtitles-switch')), findsNothing);

    await tester.tap(find.byKey(const Key('subtitle-lang-en')));
    await tester.pump();
    expect(mediaLanguage.subtitleLang, 'en');
    expect(mediaLanguage.audioLang, 'ru');

    await tester.tap(find.byKey(const Key('audio-lang-original')));
    await tester.pump();
    expect(mediaLanguage.audioLang, 'original');
    expect(mediaLanguage.subtitleLang, 'en');
  });

  group('VideoController.subtitleLayout', () {
    test('aligns vertical 9:16 video at 25% of rendered height and accounts for cover crop',
        () {
      final phone = VideoController.subtitleLayout(
        boxSize: const Size(393, 773),
        videoSize: const Size(1080, 1920),
        isVertical: true,
      );
      expect(phone.bottomCenter, closeTo(193.25, 0.01));
      expect(phone.compact, isFalse);

      // Wider/shorter container where BoxFit.cover crops 30 dp off top and bottom
      final cropped = VideoController.subtitleLayout(
        boxSize: const Size(360, 580),
        videoSize: const Size(1080, 1920),
        isVertical: true,
      );
      expect(cropped.bottomCenter, closeTo(130.0, 0.01));
      expect(cropped.compact, isFalse);
    });

    test('aligns horizontal 16:9 video at 12% of rendered height in portrait and landscape',
        () {
      // Landscape 16:9 inside AspectRatio(16/9) in portrait mode
      final portraitBox = VideoController.subtitleLayout(
        boxSize: const Size(393, 221.0625),
        videoSize: const Size(1920, 1080),
        isVertical: false,
      );
      expect(portraitBox.bottomCenter, closeTo(26.5275, 0.01));
      expect(portraitBox.compact, isTrue);

      // Landscape 16:9 inside full-screen portrait box (e.g. handoff)
      final letterboxed = VideoController.subtitleLayout(
        boxSize: const Size(393, 773),
        videoSize: const Size(1920, 1080),
        isVertical: false,
      );
      expect(letterboxed.bottomCenter, closeTo(302.49625, 0.01));
      expect(letterboxed.compact, isTrue);

      // Landscape 16:9 in a tall/fullscreen landscape viewport uses full font size
      final fullscreenLandscape = VideoController.subtitleLayout(
        boxSize: const Size(844, 390),
        videoSize: const Size(1920, 1080),
        isVertical: false,
      );
      expect(fullscreenLandscape.bottomCenter, closeTo(46.8, 0.01));
      expect(fullscreenLandscape.compact, isFalse);
    });
  });
}
