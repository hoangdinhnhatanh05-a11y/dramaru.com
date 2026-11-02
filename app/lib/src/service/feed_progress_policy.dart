// Feed previews must not fill «Продолжить» after a quick swipe. These thresholds
// use actual playback time, never the media position (which can jump on seek).
const feedViewMinimumPlayback = Duration(seconds: 5);
const feedContinueMinimumPlayback = Duration(seconds: 30);
const feedProgressSaveInterval = Duration(seconds: 10);

enum FeedProgressTarget { episodeView, continueWatching }

class FeedProgressPolicy {
  bool _opened = false;
  bool _continueWatching = false;
  Duration? _lastSavedAt;
  FeedProgressTarget? _lastTarget;

  void open() => _opened = true;

  FeedProgressTarget? next({required Duration played, bool force = false}) {
    // Leaving/backgrounding/completion cannot bypass the minimum viewing time.
    if (played < feedViewMinimumPlayback) return null;
    _continueWatching =
        _continueWatching || _opened || played >= feedContinueMinimumPlayback;
    final target = _continueWatching
        ? FeedProgressTarget.continueWatching
        : FeedProgressTarget.episodeView;
    final last = _lastSavedAt;
    if (!force &&
        target == _lastTarget &&
        last != null &&
        played - last < feedProgressSaveInterval) {
      return null;
    }
    _lastSavedAt = played;
    _lastTarget = target;
    return target;
  }
}
