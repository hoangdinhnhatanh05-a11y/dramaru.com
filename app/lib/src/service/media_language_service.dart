import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';

// The viewer's choice for dubbed episodes, kept on this device:
// - audioLang: the language heard (its own audio track in the HLS stream).
//   null = the episode's default track (Russian). Every player follows it at
//   once: switching is a track change, the video keeps playing.
// - subtitlesOn: show the subtitles of that language (WebVTT), off by default.
// Episodes without the chosen language play their default track.
class MediaLanguageService extends ChangeNotifier {
  static const _langKey = 'media_audio_lang';
  static const _subsKey = 'media_subtitles_on';

  String? _audioLang;
  bool _subtitlesOn = false;
  bool _loaded = false;

  String? get audioLang => _audioLang;
  bool get subtitlesOn => _subtitlesOn;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _audioLang = prefs.getString(_langKey);
      _subtitlesOn = prefs.getBool(_subsKey) ?? false;
      notifyListeners();
    } catch (_) {
      // defaults for this run
    }
  }

  /// The track to play from [tracks]: the chosen language if the episode has
  /// it, else its default track, else the first one. null without tracks.
  MediaTrack? pick(List<MediaTrack> tracks) {
    if (tracks.isEmpty) return null;
    for (final t in tracks) {
      if (t.lang == _audioLang) return t;
    }
    for (final t in tracks) {
      if (t.isDefault) return t;
    }
    return tracks.first;
  }

  Future<void> setAudioLang(String lang) async {
    if (_audioLang == lang) return;
    _audioLang = lang;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_langKey, lang);
    } catch (_) {
      // kept for this run only
    }
  }

  Future<void> setSubtitlesOn(bool on) async {
    if (_subtitlesOn == on) return;
    _subtitlesOn = on;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_subsKey, on);
    } catch (_) {
      // kept for this run only
    }
  }
}

final mediaLanguage = MediaLanguageService()..load();
