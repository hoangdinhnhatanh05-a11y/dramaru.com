import 'dart:async';

class WatchProgress {
  const WatchProgress(this.dramaId, this.episode, this.seconds, this.watchedAt);
  final String dramaId;
  final int episode;
  final int seconds;
  final DateTime watchedAt;
  Map<String, dynamic> toJson() => {
        'drama': dramaId,
        'episode': episode,
        'seconds': seconds,
        'at': watchedAt.toUtc().toIso8601String()
      };
  static WatchProgress fromJson(Map<String, dynamic> value) => WatchProgress(
      value['drama'] as String,
      value['episode'] as int,
      value['seconds'] as int,
      DateTime.parse(value['at'] as String));
}

// Latest unsent position per series. The owner and timestamp travel with every write.
class ProgressQueue {
  ProgressQueue({required this.send, required this.persist, this.onSaved});
  final Future<void> Function(String owner, WatchProgress progress) send;
  final Future<void> Function(Map<String, dynamic> snapshot) persist;
  final void Function()? onSaved;
  String? owner;
  int _generation = 0;
  final Map<String, WatchProgress> _pending = {};
  Future<void>? _flushing;
  Future<void> _writes = Future.value();
  WatchProgress? pending(String dramaId) => _pending[dramaId];

  Future<void> bind(String? next, {Map<String, dynamic>? restored}) async {
    if (owner == next && restored == null) return;
    owner = next;
    _generation++;
    _pending.clear();
    _flushing = null;
    if (next != null && restored?['owner'] == next) {
      for (final raw in (restored?['items'] as List? ?? []).take(100)) {
        try {
          final p = WatchProgress.fromJson(Map<String, dynamic>.from(raw));
          if (p.episode > 0 && p.seconds >= 0) _pending[p.dramaId] = p;
        } catch (_) {/* discard malformed local cache, never block playback */}
      }
    }
    await _save();
  }

  Future<void> enqueue(String expectedOwner, WatchProgress p) async {
    if (owner != expectedOwner) return;
    _pending.remove(p.dramaId);
    _pending[p.dramaId] = p;
    if (_pending.length > 100) _pending.remove(_pending.keys.first);
    await _save();
  }

  Future<void> _save() {
    final snapshot = {
      'owner': owner,
      'items': _pending.values.map((p) => p.toJson()).toList()
    };
    // Serialize disk writes so logout cannot be overwritten by an older write.
    _writes = _writes
        .catchError((_) {})
        .then((_) => persist(snapshot))
        .catchError((_) {});
    return _writes;
  }

  Future<void> flush() {
    if (_flushing != null) return _flushing!;
    late Future<void> work;
    work = _flush().whenComplete(() {
      if (identical(_flushing, work)) _flushing = null;
    });
    return _flushing = work;
  }

  Future<void> _flush() async {
    final epoch = _generation, user = owner;
    if (user == null) return;
    while (epoch == _generation && _pending.isNotEmpty) {
      final p = _pending.values.first;
      try {
        await send(user, p);
      } catch (_) {
        return;
      }
      if (epoch != _generation) return;
      if (identical(_pending[p.dramaId], p)) _pending.remove(p.dramaId);
      await _save();
      onSaved?.call();
    }
  }
}
