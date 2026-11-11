// Age marks of 436-ФЗ: «12+» / «18+» on covers and in the player corner for
// the first seconds of an episode. 18+ dramas are left out of the feed,
// the home tabs and search until the viewer turns on «Показывать сериалы
// 18+» (genre sheet), and ask «Мне исполнилось 18 лет» once per device
// before anything plays.
// The test makes its own two dramas with the local service-role key and
// deletes them afterwards:
//   flutter test integration_test/age_rating_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/search_page.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_player.dart';
import 'package:phim_ngan_ai/src/widgets/age_badge.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

import 'helpers.dart';

// A 12+ and an 18+ drama with the videos of a sample drama the other tests
// play too. Returns their ids.
Future<(String, String)> createRatedDramas(
    String teen, String adult, int stamp) async {
  final sample = await adminSelect(
      'dramas?select=id,cover_url&title=ilike.*${Uri.encodeQueryComponent('Перерождение')}*&limit=1');
  final episodes = await adminSelect(
      'episodes?select=video_url,cover_url,duration_seconds,width,height'
      '&drama_id=eq.${sample.single['id']}&order=episode_number&limit=1');
  final dramas = await adminInsert('dramas', [
    for (final (title, age) in [(teen, 12), (adult, 18)])
      {
        'title': title,
        'description': 'Тестовый сериал $stamp',
        'cover_url': sample.single['cover_url'],
        'orientation': 0,
        'free_episodes': 1,
        'episode_price': 10,
        'sort_order': 900,
        'age_rating': age,
      },
  ]);
  final ids = {for (final d in dramas) d['age_rating'] as int: d['id'] as String};
  await adminInsert('episodes', [
    for (final id in ids.values)
      {'drama_id': id, 'episode_number': 1, ...episodes.single},
  ]);
  return (ids[12]!, ids[18]!);
}

// ids of every drama get_drama_feed returns, page by page
Future<Set<String>> feedDramaIds() async {
  final ids = <String>{};
  for (var offset = 0;; offset += 50) {
    final page = await adminRpc(
        'get_drama_feed', {'p_offset': offset, 'p_page_size': 50}) as List;
    if (page.isEmpty) {
      return ids;
    }
    ids.addAll(page.map((e) => e['drama_meta']['drama_id'] as String));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('age marks, hidden 18+ and the 18+ question', (tester) async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final teen = '[Тест] Подросток $stamp';
    final adult = '[Тест] Взрослый $stamp';
    final (teenId, adultId) = await createRatedDramas(teen, adult, stamp);
    addTearDown(() => adminDelete(
        'dramas', 'description=eq.${Uri.encodeQueryComponent('Тестовый сериал $stamp')}'));

    // the feed autoplays without asking: 18+ never goes there
    final feed = await feedDramaIds();
    expect(feed, contains(teenId));
    expect(feed, isNot(contains(adultId)));

    // a device where nobody has confirmed their age yet
    await ageGate.reset();
    app.main();
    await waitForHome(tester);

    Future<void> searchStamp() async {
      await openSearch(tester);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(find.byType(TextField).first, '$stamp');
    }

    // 18+ is hidden: search finds only the 12+ drama, with its mark
    await searchStamp();
    await pumpUntil(tester, () => visible(find.byKey(Key('age-badge-$teenId'))),
        reason: '12+ drama in the search results');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(DramaCoverTile), findsOneWidget);
    expect(find.text(adult), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(Key('age-badge-$teenId')),
            matching: find.text(l10n.ageRatingMark(12))),
        findsOneWidget);
    expectRussianOnly('search with age marks');

    // the mark of the player page (the feed tab has its own, behind it);
    // IgnorePointer makes it not hit-testable
    final playerMark = find.descendant(
        of: find.byType(DramaPlayerView), matching: find.byType(PlayerAgeMark));
    double markOpacity() => tester
        .widget<AnimatedOpacity>(find
            .descendant(of: playerMark, matching: find.byType(AnimatedOpacity))
            .first)
        .opacity;
    bool markShown() => playerMark.evaluate().isNotEmpty && markOpacity() == 1;
    bool onSearch() =>
        find.byType(DramaPlayerView).evaluate().isEmpty &&
        visible(find.byType(SearchPage));
    final gate = find.byKey(const Key('adult-gate'));

    // 12+: plays at once, «12+» in the corner, gone after a few seconds
    await tester.tap(find.text(teen));
    await pumpUntil(tester, anyVideoPlaying, reason: '12+ drama playing');
    expect(gate, findsNothing);
    await pumpUntil(tester, markShown, reason: 'age mark in the player');
    expect(
        find.descendant(
            of: playerMark, matching: find.text(l10n.ageRatingMark(12))),
        findsOneWidget);
    await pumpUntil(tester, () => markOpacity() == 0,
        reason: 'age mark hidden after 5 s',
        timeout: const Duration(seconds: 15));
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, onSearch, reason: 'back to the search page');

    // an 18+ drama opened some other way («Мой список», a link): the
    // question comes first and nothing plays behind it; «Назад» closes it
    final adultMeta = DramaMeta.fromJson((await adminRpc('search_dramas',
            {'p_query': '$stamp', 'p_include_adult': true}) as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((d) => d['drama_id'] == adultId));
    void openAdult() => Navigator.of(tester.element(find.byType(SearchPage)))
        .pushNamed('/drama_player',
            arguments: {'dramaMeta': adultMeta, 'order': 1});

    if (!adultContentAvailable) {
      // iOS (App Store 16+): an 18+ drama never plays, there is no question
      // to answer and no «Показывать сериалы 18+» switch
      openAdult();
      await pumpUntil(tester, onSearch, reason: 'iOS: 18+ drama refused');
      expect(gate, findsNothing);
      expect(anyVideoPlaying(), isFalse);
      await closeSearch(tester);
      await tester.tap(find.byKey(const Key('home-filter')));
      await pumpUntil(
          tester, () => visible(find.byKey(const Key('genre-sheet'))),
          reason: 'genre sheet');
      expect(find.byKey(const Key('show-adult-switch')), findsNothing);
      // a choice stored before this rule does not list 18+ either
      await ageGate.confirm();
      await ageGate.setShowAdult(true);
      expect(ageGate.showAdult, isFalse);
      expect(await ageGate.includeAdult(), isFalse);
      await tester.tapAt(const Offset(200, 100));
      await ageGate.reset();
      return;
    }

    openAdult();
    await pumpUntil(tester, () => visible(gate), reason: '18+ question');
    expect(find.text(l10n.adultGateTitle), findsOneWidget);
    expectRussianOnly('18+ question');
    await tester.pump(const Duration(seconds: 2));
    expect(anyVideoPlaying(), isFalse);
    expect(await ageGate.isConfirmed(), isFalse);
    await tester.tap(find.byKey(const Key('adult-gate-back')));
    await pumpUntil(tester, onSearch, reason: 'declined: back to search');
    expect(anyVideoPlaying(), isFalse);

    // asked again; after confirming it plays with «18+» in the corner
    openAdult();
    await pumpUntil(tester, () => visible(gate), reason: '18+ question again');
    await tester.tap(find.byKey(const Key('adult-gate-confirm')));
    await pumpUntil(tester, anyVideoPlaying, reason: '18+ drama playing');
    expect(gate, findsNothing);
    expect(await ageGate.isConfirmed(), isTrue);
    await pumpUntil(tester, markShown, reason: '18+ mark in the player');
    expect(
        find.descendant(
            of: playerMark, matching: find.text(l10n.ageRatingMark(18))),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, onSearch, reason: 'back to the search page');

    // remembered on this device: no question the next time
    openAdult();
    await pumpUntil(tester, anyVideoPlaying, reason: '18+ drama without asking');
    expect(gate, findsNothing);
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, onSearch, reason: 'back to the search page');
    // confirming the age alone does not list 18+ dramas
    expect(ageGate.showAdult, isFalse);
    await closeSearch(tester);

    // «Показывать сериалы 18+» in the genre sheet; on a device that never
    // confirmed, it asks first and «Отмена» keeps it off
    final switchTile = find.byKey(const Key('show-adult-switch'));
    bool switchOn() => tester.widget<SwitchListTile>(switchTile).value;
    await ageGate.reset();
    await tester.tap(find.byKey(const Key('home-filter')));
    // the sheet slides up first
    await pumpUntil(tester, () => visible(switchTile.hitTestable()),
        reason: 'genre sheet');
    expect(switchOn(), isFalse);
    await tester.tap(switchTile);
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('adult-confirm-dialog'))),
        reason: '18+ confirmation');
    expectRussianOnly('18+ confirmation');
    await tester.tap(find.text(l10n.cancel));
    await tester.pump(const Duration(milliseconds: 500));
    expect(switchOn(), isFalse);
    expect(ageGate.showAdult, isFalse);
    // «Мне исполнилось 18 лет» turns it on
    await tester.tap(switchTile);
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('adult-confirm-yes'))),
        reason: '18+ confirmation again');
    await tester.tap(find.byKey(const Key('adult-confirm-yes')));
    await pumpUntil(tester, switchOn, reason: 'switch on');
    expect(await ageGate.isConfirmed(), isTrue);
    expect(ageGate.showAdult, isTrue);
    await tester.tapAt(const Offset(200, 100));
    await pumpUntil(tester, () => !visible(switchTile), reason: 'sheet closed');

    // now search lists the 18+ drama too, with its mark
    await searchStamp();
    await pumpUntil(
        tester, () => find.byType(DramaCoverTile).evaluate().length == 2,
        reason: 'both dramas in the search results');
    expect(
        find.descendant(
            of: find.byKey(Key('age-badge-$adultId')),
            matching: find.text(l10n.ageRatingMark(18))),
        findsOneWidget);
    await closeSearch(tester);
    await ageGate.reset();
  });
}
