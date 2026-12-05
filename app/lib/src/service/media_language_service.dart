import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

typedef RemoteMediaLanguageFetcher = Future<Map<String, dynamic>?> Function();
typedef RemoteMediaLanguageSaver = Future<void> Function(
    {String? lang, bool? subtitlesOn});

// The viewer's language choice for dubbed episodes:
// - audioLang: preferred language ('ru' by default).
// - subtitlesOn: show WebVTT subtitles, on by default.
// Stored per account in the database (profiles.media_lang / subtitles_on) via
// get_my_media_language / set_my_media_language and cached locally by owner.
class MediaLanguageService extends ChangeNotifier {
  static const defaultLang = 'ru';
  static const _langKeyPrefix = 'media_audio_lang';
  static const _subsKeyPrefix = 'media_subtitles_on';

  MediaLanguageService({
    RemoteMediaLanguageFetcher? fetchRemote,
    RemoteMediaLanguageSaver? saveRemote,
  })  : _fetchRemote = fetchRemote ?? _defaultFetchRemote,
        _saveRemote = saveRemote ?? _defaultSaveRemote;

  final RemoteMediaLanguageFetcher _fetchRemote;
  final RemoteMediaLanguageSaver _saveRemote;

  String _audioLang = defaultLang;
  bool _subtitlesOn = true;
  String? _owner;
  bool _loaded = false;
  int _revision = 0;

  String get audioLang => _audioLang;
  bool get subtitlesOn => _subtitlesOn;

  static Future<Map<String, dynamic>?> _defaultFetchRemote() async {
    final res = await Request.rpc('get_my_media_language');
    return res is Map<String, dynamic> ? res : null;
  }

  static Future<void> _defaultSaveRemote({String? lang, bool? subtitlesOn}) =>
      Request.rpc('set_my_media_language', {
        'p_lang': lang,
        'p_subtitles_on': subtitlesOn,
      });

  String _langKey(String? owner) => '$_langKeyPrefix.${owner ?? 'guest'}';
  String _subsKey(String? owner) => '$_subsKeyPrefix.${owner ?? 'guest'}';

  Future<void> load() => syncForAccount(owner: _owner);

  Future<void> syncForAccount({String? owner, bool force = false}) async {
    if (_loaded && _owner == owner && !force) return;
    _loaded = true;
    _owner = owner;
    final rev = ++_revision;

    var nextLang = defaultLang;
    var nextSubs = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      nextLang = prefs.getString(_langKey(owner)) ?? defaultLang;
      nextSubs = prefs.getBool(_subsKey(owner)) ?? true;
    } catch (_) {
      // keep defaults for this run
    }
    if (rev != _revision) return;
    _apply(nextLang, nextSubs);

    if (owner == null) return;
    try {
      final remote = await _fetchRemote();
      if (rev != _revision || remote == null) return;
      final remoteLang = remote['lang'] as String?;
      final remoteSubs = remote['subtitles_on'] as bool?;
      final resolvedLang =
          (remoteLang != null && remoteLang.isNotEmpty) ? remoteLang : nextLang;
      final resolvedSubs = remoteSubs ?? nextSubs;
      _apply(resolvedLang, resolvedSubs);
      await _saveLocal(owner, resolvedLang, resolvedSubs);
    } catch (_) {
      // offline or uninitialized Supabase: keep local cache
    }
  }

  void _apply(String lang, bool subs) {
    if (_audioLang == lang && _subtitlesOn == subs) return;
    _audioLang = lang;
    _subtitlesOn = subs;
    notifyListeners();
  }

  Future<void> _saveLocal(String? owner, String lang, bool subs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_langKey(owner), lang);
      await prefs.setBool(_subsKey(owner), subs);
    } catch (_) {
      // kept for this run only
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
    _revision++;
    notifyListeners();
    final owner = _owner;
    await _saveLocal(owner, _audioLang, _subtitlesOn);
    if (owner != null) {
      unawaited(_persistRemote(lang: lang));
    }
  }

  Future<void> setSubtitlesOn(bool on) async {
    if (_subtitlesOn == on) return;
    _subtitlesOn = on;
    _revision++;
    notifyListeners();
    final owner = _owner;
    await _saveLocal(owner, _audioLang, _subtitlesOn);
    if (owner != null) {
      unawaited(_persistRemote(subtitlesOn: on));
    }
  }

  Future<void> _persistRemote({String? lang, bool? subtitlesOn}) async {
    try {
      await _saveRemote(lang: lang, subtitlesOn: subtitlesOn);
    } catch (_) {
      // saved locally; next account sync or change will retry
    }
  }
}

final mediaLanguage = MediaLanguageService()..load();
