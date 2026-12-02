import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/language_setting.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final json = {
    'vid': 'e1',
    'order': 1,
    'play_url': 'https://api.example.test/functions/v1/hls/e1/master.m3u8?exp=1&sig=x',
    'audio_tracks': [
      {'lang': 'ru', 'hls_lang': 'ru', 'name': 'Русский', 'default': true},
      {'lang': 'original', 'hls_lang': 'zh', 'name': 'Оригинал', 'default': false},
    ],
    'subtitles': [
      {'lang': 'ru', 'name': 'Русский', 'url': 'https://api.example.test/sub-ru.vtt'},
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

  test('pick: chosen language, else the default track', () async {
    SharedPreferences.setMockInitialValues({});
    final service = MediaLanguageService();
    await service.load();
    final tracks = VideoMeta.fromJson(json).audioTracks;

    expect(service.pick(tracks)?.lang, 'ru');
    await service.setAudioLang('original');
    expect(service.pick(tracks)?.lang, 'original');
    await service.setAudioLang('en'); // not in this episode
    expect(service.pick(tracks)?.lang, 'ru');
    expect(service.pick(const []), isNull);

    await service.setSubtitlesOn(true);
    final again = MediaLanguageService();
    await again.load();
    expect(again.audioLang, 'en');
    expect(again.subtitlesOn, isTrue);
  });

  testWidgets('CC button toggles subtitles for every episode', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await mediaLanguage.load();
    await mediaLanguage.setSubtitlesOn(false);
    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: SubtitlesButton(size: 44, fontSize: 12)),
    ));
    expect(find.byIcon(Icons.closed_caption_off_outlined), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitles-button')));
    await tester.pump();
    expect(mediaLanguage.subtitlesOn, isTrue);
    expect(find.byIcon(Icons.closed_caption), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitles-button')));
    await tester.pump();
    expect(mediaLanguage.subtitlesOn, isFalse);
  });
}
