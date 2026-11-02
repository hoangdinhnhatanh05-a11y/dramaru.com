// Measures actual playback time. Seeking, buffering and time spent paused do
// not count; playback speed is converted back to elapsed viewing time.
class PlaybackEngagement {
  Duration played = Duration.zero;
  Duration? _position;
  Duration? _at;
  bool _playing = false;
  bool _counted = false;

  bool sample(
      {required Duration position,
      required Duration at,
      required bool playing,
      double speed = 1}) {
    final previous = _position;
    final previousAt = _at;
    if (_playing &&
        playing &&
        previous != null &&
        previousAt != null &&
        speed > 0) {
      final media = position.inMicroseconds - previous.inMicroseconds;
      final wall = at.inMicroseconds - previousAt.inMicroseconds;
      if (media > 0 && wall > 0 && media <= wall * speed + 250000) {
        final elapsed = (media / speed).round();
        played += Duration(microseconds: elapsed < wall ? elapsed : wall);
      }
    }
    _position = position;
    _at = at;
    _playing = playing;
    if (!_counted && played >= const Duration(seconds: 5)) {
      _counted = true;
      return true;
    }
    return false;
  }

  void discontinuity() {
    _position = null;
    _at = null;
    _playing = false;
  }
}
