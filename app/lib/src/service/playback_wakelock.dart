import 'package:wakelock_plus/wakelock_plus.dart';

// Keeps the screen on only while some video really plays. The wakelock is
// app-wide (iOS idleTimerDisabled, Android FLAG_KEEP_SCREEN_ON): tying it to
// the feed or player screens kept the screen on in every tab once the feed
// had been opened, and let it switch off while the feed played after a player
// closed. Each video controller reports its own state here.
class PlaybackWakelock {
  PlaybackWakelock({Future<void> Function(bool on)? toggle})
      : _toggle = toggle ?? ((on) => WakelockPlus.toggle(enable: on));

  final Future<void> Function(bool on) _toggle;
  final _playing = <Object>{};
  bool _on = false;

  bool get isOn => _on;

  void setPlaying(Object video, bool playing) {
    final changed = playing ? _playing.add(video) : _playing.remove(video);
    if (!changed) return;
    final want = _playing.isNotEmpty;
    if (want == _on) return;
    _on = want;
    _toggle(want).catchError((_) {});
  }
}

final playbackWakelock = PlaybackWakelock();
