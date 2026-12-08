import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/video_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

typedef RemoteMediaLanguageFetcher = Future<Map<String, dynamic>?> Function();
typedef RemoteMediaLanguageSaver = Future<void> Function(
    {String? lang, String? subtitleLang});

// The viewer's language choice for dubbed episodes:
// - audioLang: preferred dub language ('ru' by default).
// - subtitleLang: preferred WebVTT subtitle language ('ru' by default).
// Subtitles are always on; audio and subtitle languages are chosen separately.
// Stored per account in the database (profiles.media_lang / subtitle_lang) via
// get_my_media_language / set_my_media_language and cached locally by owner.
class MediaLanguageService extends ChangeNotifier {
  static const defaultLang = 'ru';
  static const _langKeyPrefix = 'media_audio_lang';
  static const _subLangKeyPrefix = 'media_subtitle_lang';

  MediaLanguageService({
    RemoteMediaLanguageFetcher? fetchRemote,
    RemoteMediaLanguageSaver? saveRemote,
  })  : _fetchRemote = fetchRemote ?? _defaultFetchRemote,
        _saveRemote = saveRemote ?? _defaultSaveRemote;

  final RemoteMediaLanguageFetcher _fetchRemote;
  final RemoteMediaLanguageSaver _saveRemote;

  String _audioLang = defaultLang;
  String _subtitleLang = defaultLang;
  String? _owner;
  bool _loaded = false;
  int _revision = 0;

  String get audioLang => _audioLang;
  String get subtitleLang => _subtitleLang;

  static Future<Map<String, dynamic>?> _defaultFetchRemote() async {
    final res = await Request.rpc('get_my_media_language');
    return res is Map<String, dynamic> ? res : null;
  }

  static Future<void> _defaultSaveRemote(
          {String? lang, String? subtitleLang}) =>
      Request.rpc('set_my_media_language', {
        'p_lang': lang,
        'p_subtitle_lang': subtitleLang,
      });

  String _langKey(String? owner) => '$_langKeyPrefix.${owner ?? 'guest'}';
  String _subLangKey(String? owner) => '$_subLangKeyPrefix.${owner ?? 'guest'}';

  Future<void> load() => syncForAccount(owner: _owner);

  Future<void> syncForAccount({String? owner, bool force = false}) async {
    if (_loaded && _owner == owner && !force) return;
    _loaded = true;
    _owner = owner;
    final rev = ++_revision;

    var nextLang = defaultLang;
    var nextSub = defaultLang;
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedLang = prefs.getString(_langKey(owner));
      nextLang = savedLang ?? defaultLang;
      nextSub = prefs.getString(_subLangKey(owner)) ?? savedLang ?? defaultLang;
    } catch (_) {
      // keep defaults for this run
    }
    if (rev != _revision) return;
    _apply(nextLang, nextSub);

    if (owner == null) return;
    try {
      final remote = await _fetchRemote();
      if (rev != _revision || remote == null) return;
      final remoteLang = remote['lang'] as String?;
      final remoteSub = remote['subtitle_lang'] as String?;
      final resolvedLang =
          (remoteLang != null && remoteLang.isNotEmpty) ? remoteLang : nextLang;
      final resolvedSub =
          (remoteSub != null && remoteSub.isNotEmpty) ? remoteSub : nextSub;
      _apply(resolvedLang, resolvedSub);
      await _saveLocal(owner, resolvedLang, resolvedSub);
    } catch (_) {
      // offline or uninitialized Supabase: keep local cache
    }
  }

  void _apply(String lang, String subLang) {
    if (_audioLang == lang && _subtitleLang == subLang) return;
    _audioLang = lang;
    _subtitleLang = subLang;
    notifyListeners();
  }

  Future<void> _saveLocal(String? owner, String lang, String subLang) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_langKey(owner), lang);
      await prefs.setString(_subLangKey(owner), subLang);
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

  /// The subtitle track to display from [subtitles] (ignoring entries without
  /// a URL): the chosen subtitle language, else [audio]'s language, else
  /// [defaultLang], else the first usable subtitle. null when none exist.
  MediaTrack? pickSubtitle(List<MediaTrack> subtitles, {MediaTrack? audio}) {
    final usable = [
      for (final s in subtitles)
        if (s.url != null) s,
    ];
    if (usable.isEmpty) return null;
    final candidates = <String>[
      _subtitleLang,
      if (audio != null) audio.lang,
      defaultLang,
    ];
    for (final want in candidates) {
      for (final s in usable) {
        if (s.lang == want) return s;
      }
    }
    return usable.first;
  }

  Future<void> setAudioLang(String lang) async {
    if (_audioLang == lang) return;
    _audioLang = lang;
    _revision++;
    notifyListeners();
    final owner = _owner;
    await _saveLocal(owner, _audioLang, _subtitleLang);
    if (owner != null) {
      unawaited(_persistRemote(lang: lang));
    }
  }

  Future<void> setSubtitleLang(String lang) async {
    if (_subtitleLang == lang) return;
    _subtitleLang = lang;
    _revision++;
    notifyListeners();
    final owner = _owner;
    await _saveLocal(owner, _audioLang, _subtitleLang);
    if (owner != null) {
      unawaited(_persistRemote(subtitleLang: lang));
    }
  }

  Future<void> _persistRemote({String? lang, String? subtitleLang}) async {
    try {
      await _saveRemote(lang: lang, subtitleLang: subtitleLang);
    } catch (_) {
      // saved locally; next account sync or change will retry
    }
  }
}

final mediaLanguage = MediaLanguageService()..load();
