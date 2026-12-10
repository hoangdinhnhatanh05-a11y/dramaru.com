import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/genre_preferences_page.dart';
import 'package:phim_ngan_ai/src/service/feed_signal_service.dart';
import 'package:phim_ngan_ai/src/service/playback_engagement.dart';
import 'package:phim_ngan_ai/src/widgets/recommendation_settings.dart';

void main() {
  test('shown after 1s; fast swipe skips; open suppresses skip and is unique',
      () {
    final events = <String>[];
    void emit(String id, String kind) => events.add('$id:$kind');
    final a = FeedExposure('a', emit);
    a.tick(const Duration(milliseconds: 999), Duration.zero);
    expect(events, isEmpty);
    a.tick(const Duration(milliseconds: 1), const Duration(seconds: 1));
    a.leave(swiped: true);
    a.leave(swiped: true);
    expect(events, ['a:shown', 'a:skip']);
    final b = FeedExposure('b', emit);
    b.open();
    b.open();
    b.leave(swiped: true);
    expect(events, ['a:shown', 'a:skip', 'b:open']);
    final c = FeedExposure('c', emit);
    c.tick(const Duration(seconds: 3), const Duration(seconds: 3));
    c.leave(swiped: true);
    expect(events.last, 'c:shown');
    FeedExposure('background', emit).leave(swiped: false);
    expect(events.where((e) => e.startsWith('background')), isEmpty);
  });

  test('hide emits once, suppresses skip, and is accepted by buffer', () async {
    final events = <String>[];
    final exp = FeedExposure('h1', (id, kind) => events.add('$id:$kind'));
    exp.tick(const Duration(seconds: 1), const Duration(milliseconds: 500));
    exp.hide();
    exp.hide();
    exp.leave(swiped: true);
    expect(events, ['h1:shown', 'h1:hide']);

    final batches = <List<Map<String, String>>>[];
    final buffer = FeedSignalBuffer(
        send: (e) async => batches.add(e),
        owner: () => 'u1',
        enabled: () => true);
    buffer.add('h1', 'hide');
    buffer.add('h1', 'bogus');
    await buffer.flush();
    expect(batches.single, [
      {'drama_id': 'h1', 'kind': 'hide'}
    ]);
    buffer.dispose();
  });

  testWidgets(
      'buffer flushes at 50, after 10s and on background; failures drop',
      (tester) async {
    final batches = <List<Map<String, String>>>[];
    var user = 'one';
    var enabled = true;
    final buffer = FeedSignalBuffer(
        send: (events) async {
          batches.add(events);
        },
        owner: () => user,
        enabled: () => enabled);
    for (var i = 0; i < 50; i++) {
      buffer.add('$i', 'shown');
    }
    await tester.pump();
    expect(batches.single.length, 50);
    buffer.add('timed', 'open');
    await tester.pump(const Duration(seconds: 10));
    expect(batches.last.single['drama_id'], 'timed');
    buffer.add('background', 'shown');
    await buffer.flush();
    expect(batches.last.single['drama_id'], 'background');
    buffer.add('old-account', 'shown');
    user = 'two';
    await buffer.flush();
    expect(batches.length, 3);
    buffer.add('off', 'shown');
    enabled = false;
    await buffer.flush();
    expect(batches.length, 3);
    buffer.dispose();
    final failing = FeedSignalBuffer(
        send: (_) async => throw StateError('offline'),
        owner: () => 'one',
        enabled: () => true);
    failing.add('x', 'skip');
    await failing.flush();
    await failing.flush();
    failing.dispose();
  });

  test('only five actual seconds count; seek, pause, buffering and speed', () {
    final clock = PlaybackEngagement();
    bool sample(int position, int at,
            {bool playing = true, double speed = 1}) =>
        clock.sample(
            position: Duration(milliseconds: position),
            at: Duration(milliseconds: at),
            playing: playing,
            speed: speed);
    expect(sample(0, 0), isFalse);
    expect(sample(4000, 4000), isFalse);
    clock.discontinuity();
    expect(sample(80000, 4100), isFalse); // seek cannot count
    expect(sample(80000, 14100, playing: false), isFalse);
    expect(sample(80000, 15100), isFalse);
    expect(sample(81000, 16100), isTrue);
    expect(sample(82000, 17100), isFalse); // one call per visit
    final fast = PlaybackEngagement();
    fast.sample(
        position: Duration.zero, at: Duration.zero, playing: true, speed: 2);
    expect(
        fast.sample(
            position: const Duration(seconds: 5),
            at: const Duration(milliseconds: 2500),
            playing: true,
            speed: 2),
        isFalse);
    expect(
        fast.sample(
            position: const Duration(seconds: 10),
            at: const Duration(seconds: 5),
            playing: true,
            speed: 2),
        isTrue);
    final jump = PlaybackEngagement();
    jump.sample(position: Duration.zero, at: Duration.zero, playing: true);
    expect(
        jump.sample(
            position: const Duration(seconds: 60),
            at: const Duration(seconds: 1),
            playing: true),
        isFalse);
    expect(jump.played, Duration.zero);
  });

  Widget app(Widget child) => MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child);

  testWidgets(
      'onboarding selects at most five, saves normalized tags and skips',
      (tester) async {
    final genres = [
      'Романтика',
      'Комедия',
      'Драма',
      'Боевик',
      'Триллер',
      'Фантастика'
    ];
    List<String>? saved;
    var done = 0;
    await tester.pumpWidget(app(GenrePreferencesPage(
        onDone: () => done++,
        loadGenres: () async => genres,
        save: (tags) async => saved = tags)));
    await tester.pumpAndSettle();
    expect(find.text('Что вам нравится?'), findsOneWidget);
    for (final g in genres) {
      await tester.tap(find.text(g));
      await tester.pump();
    }
    expect(
        tester
            .widgetList<FilterChip>(find.byType(FilterChip))
            .where((c) => c.selected)
            .length,
        5);
    await tester.tap(find.byKey(const Key('reco-genres-save')));
    await tester.pumpAndSettle();
    expect(saved!.length, 5);
    expect(saved!.first, 'романтика');
    expect(done, 1);
    await tester.tap(find.byKey(const Key('reco-genres-skip')));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(done, 2);
  });

  testWidgets('switch displays pending offline save and disables during saving',
      (tester) async {
    final enabled = ValueNotifier(true);
    final saving = Completer<bool>();
    await tester.pumpWidget(app(Scaffold(
        body: RecommendationSettings(
            enabled: enabled,
            save: (value) {
              enabled.value = value;
              return saving.future;
            }))));
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(enabled.value, isFalse);
    expect(
        tester
            .widget<SwitchListTile>(
                find.byKey(const Key('recommendations-switch')))
            .onChanged,
        isNull);
    saving.complete(false);
    await tester.pumpAndSettle();
    expect(find.text(lookupAppLocalizations(appLocale).recoSavedLater),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    enabled.dispose();
  });
}
