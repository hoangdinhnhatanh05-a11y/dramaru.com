import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EpisodeEndAction { next, replay }

// Viewer preference for what happens when a video finishes playing:
// - next: automatically advance to the next episode (default)
// - replay: loop / replay the current video from the start
class PlaybackSettingsService extends ChangeNotifier {
  static const _keyPrefix = 'playback_episode_end';

  EpisodeEndAction _action = EpisodeEndAction.next;
  String? _owner;
  bool _loaded = false;
  int _revision = 0;

  EpisodeEndAction get action => _action;
  bool get replayOnEnd => _action == EpisodeEndAction.replay;

  String _key(String? owner) => '$_keyPrefix.${owner ?? 'guest'}';

  static EpisodeEndAction? _parse(String? raw) => switch (raw) {
        'next' => EpisodeEndAction.next,
        'replay' => EpisodeEndAction.replay,
        _ => null,
      };

  Future<void> load() => syncForAccount(owner: _owner);

  Future<void> syncForAccount({String? owner, bool force = false}) async {
    if (_loaded && _owner == owner && !force) return;
    _loaded = true;
    _owner = owner;
    final rev = ++_revision;

    var resolved = EpisodeEndAction.next;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = _parse(prefs.getString(_key(owner)));
      if (saved != null) {
        resolved = saved;
      } else if (owner != null) {
        resolved =
            _parse(prefs.getString(_key(null))) ?? EpisodeEndAction.next;
      }
    } catch (_) {
      // keep default for this run
    }
    if (rev != _revision) return;
    if (_action != resolved) {
      _action = resolved;
      notifyListeners();
    }
  }

  Future<void> setAction(EpisodeEndAction action) async {
    final changed = _action != action;
    _action = action;
    _revision++;
    if (changed) notifyListeners();
    final owner = _owner;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(owner), action.name);
    } catch (_) {
      // kept for this run only
    }
  }
}

final playbackSettings = PlaybackSettingsService()..load();
