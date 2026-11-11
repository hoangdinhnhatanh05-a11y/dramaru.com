import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/service/playback_wakelock.dart';

void main() {
  test('the screen stays on only while at least one video plays', () {
    final calls = <bool>[];
    final lock = PlaybackWakelock(toggle: (on) async => calls.add(on));
    final feed = Object(), player = Object();

    lock.setPlaying(feed, true);
    expect(lock.isOn, isTrue);
    // a player opened on top: the feed pauses, the player plays
    lock.setPlaying(player, true);
    lock.setPlaying(feed, false);
    expect(lock.isOn, isTrue);
    // the player closes while the feed below is paused: the screen may sleep
    lock.setPlaying(player, false);
    expect(lock.isOn, isFalse);
    // the feed resumes after the player closed: the screen stays on again
    lock.setPlaying(feed, true);
    expect(lock.isOn, isTrue);
    // repeated reports do not toggle the platform again
    lock.setPlaying(feed, true);
    lock.setPlaying(player, false);
    expect(calls, [true, false, true]);
  });

  test('a platform failure is ignored', () async {
    final lock = PlaybackWakelock(toggle: (_) async => throw StateError('x'));
    lock.setPlaying(Object(), true);
    await Future<void>.delayed(Duration.zero);
    expect(lock.isOn, isTrue);
  });
}
