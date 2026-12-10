import 'dart:async';

// Bounded, best-effort queue. It never replays events under another account.
class FeedSignalBuffer {
  FeedSignalBuffer(
      {required this.send, required this.owner, required this.enabled});
  final Future<void> Function(List<Map<String, String>>) send;
  final String? Function() owner;
  final bool Function() enabled;
  final List<Map<String, String>> _events = [];
  String? _owner;
  Timer? _timer;
  bool _sending = false;

  void add(String dramaId, String kind) {
    if (_owner != owner() || !enabled()) clear();
    _owner = owner();
    if (_owner == null || !enabled()) return;
    if (!const ['shown', 'skip', 'open', 'hide'].contains(kind)) return;
    if (_events.length < 50) _events.add({'drama_id': dramaId, 'kind': kind});
    _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => flush());
    if (_events.length == 50) unawaited(flush());
  }

  Future<void> flush() async {
    if (_owner != owner() || !enabled()) clear();
    if (_sending || _events.isEmpty) return;
    final batch = List<Map<String, String>>.of(_events);
    _events.clear();
    _sending = true;
    try {
      await send(batch);
    } catch (_) {
      // Telemetry must never interrupt watching, including while offline.
    } finally {
      _sending = false;
      if (_events.length == 50) unawaited(flush());
    }
  }

  void clear() => _events.clear();
  void dispose() {
    _timer?.cancel();
    _timer = null;
    clear();
  }
}

// One visible visit. Leaving a tab/backgrounding is not a swipe/skip.
class FeedExposure {
  FeedExposure(this.dramaId, this.emit);
  final String dramaId;
  final void Function(String, String) emit;
  Duration visible = Duration.zero;
  Duration played = Duration.zero;
  bool _shown = false;
  bool _opened = false;
  bool _left = false;

  void tick(Duration visibleDelta, Duration playbackDelta) {
    if (_left) return;
    visible += visibleDelta;
    played += playbackDelta;
    if (!_shown && visible >= const Duration(seconds: 1)) {
      _shown = true;
      emit(dramaId, 'shown');
    }
  }

  void open() {
    if (!_left && !_opened) {
      _opened = true;
      emit(dramaId, 'open');
    }
  }

  void hide() {
    if (_left) return;
    _left = true;
    emit(dramaId, 'hide');
  }

  void leave({required bool swiped}) {
    if (_left) return;
    _left = true;
    if (swiped && !_opened && played < const Duration(seconds: 3)) {
      emit(dramaId, 'skip');
    }
  }
}
