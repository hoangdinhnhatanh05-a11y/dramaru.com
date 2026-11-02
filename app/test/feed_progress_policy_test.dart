import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/service/feed_progress_policy.dart';

void main() {
  test('under five actual seconds never writes, even opened or forced', () {
    for (final opened in [false, true]) {
      final policy = FeedProgressPolicy();
      if (opened) policy.open();
      for (final force in [false, true]) {
        expect(policy.next(played: Duration.zero, force: force), isNull);
        expect(
            policy.next(
                played: const Duration(milliseconds: 4999), force: force),
            isNull);
      }
    }
  });

  test(
      'five to thirty seconds only records the episode, at ten-second intervals',
      () {
    final policy = FeedProgressPolicy();
    expect(policy.next(played: const Duration(seconds: 5)),
        FeedProgressTarget.episodeView);
    expect(policy.next(played: const Duration(milliseconds: 14999)), isNull);
    expect(policy.next(played: const Duration(seconds: 15)),
        FeedProgressTarget.episodeView);
    expect(policy.next(played: const Duration(seconds: 25)),
        FeedProgressTarget.episodeView);
    expect(policy.next(played: const Duration(milliseconds: 29999)), isNull);
  });

  test('force writes one final eligible preview without promoting it', () {
    final policy = FeedProgressPolicy();
    expect(policy.next(played: const Duration(seconds: 5)),
        FeedProgressTarget.episodeView);
    expect(policy.next(played: const Duration(seconds: 6)), isNull);
    expect(policy.next(played: const Duration(seconds: 6), force: true),
        FeedProgressTarget.episodeView);
  });

  test('thirty seconds immediately promotes to continue watching', () {
    final policy = FeedProgressPolicy();
    expect(policy.next(played: const Duration(seconds: 29)),
        FeedProgressTarget.episodeView);
    expect(policy.next(played: const Duration(seconds: 30)),
        FeedProgressTarget.continueWatching);
    expect(policy.next(played: const Duration(seconds: 31)), isNull);
    expect(policy.next(played: const Duration(seconds: 31), force: true),
        FeedProgressTarget.continueWatching);
    expect(policy.next(played: const Duration(seconds: 41)),
        FeedProgressTarget.continueWatching);
  });

  test(
      'open promotes an eligible preview immediately; early open waits until five seconds',
      () {
    final policy = FeedProgressPolicy();
    policy.next(played: const Duration(seconds: 5));
    policy.open();
    expect(policy.next(played: const Duration(seconds: 6)),
        FeedProgressTarget.continueWatching);
    final early = FeedProgressPolicy()..open();
    expect(early.next(played: const Duration(seconds: 4), force: true), isNull);
    expect(early.next(played: const Duration(seconds: 5)),
        FeedProgressTarget.continueWatching);
  });
}
