// Dramas with several seasons: the «Сезон N» badge on covers, the season
// switcher in the player (the other season plays in the same player route,
// which keeps the screen awake and leaves the page below untouched) and
// «Следующий сезон» after the last episode of a season. The test makes its
// own two-season franchise with the local service-role key and deletes it
// afterwards:
//   flutter test integration_test/seasons_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/pages/search_page.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_player.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

import 'helpers.dart';

// Two seasons of a test franchise, with the videos of a sample drama that
// the other tests play too. Returns the ids of season 1 and season 2.
Future<(String, String)> createFranchise(
    String group, String title, int stamp) async {
  final sample = await adminSelect(
      'dramas?select=id,cover_url&title=ilike.*${Uri.encodeQueryComponent('Перерождение')}*&limit=1');
  final episodes = await adminSelect(
      'episodes?select=video_url,cover_url,duration_seconds,width,height'
      '&drama_id=eq.${sample.single['id']}&order=episode_number&limit=2');
  final dramas = await adminInsert('dramas', [
    for (final season in [1, 2])
      {
        'title': season == 1 ? title : '$title. Сезон 2',
        'description': 'Тестовый сериал $stamp',
        'cover_url': sample.single['cover_url'],
        'orientation': 0,
        'free_episodes': 2,
        'episode_price': 10,
        'sort_order': 900 + season,
        'season_group': group,
        'season_number': season,
      },
  ]);
  final ids = {
    for (final d in dramas) d['season_number'] as int: d['id'] as String
  };
  await adminInsert('episodes', [
    // season 1: two episodes, season 2: one
    for (final (season, number) in [(1, 1), (1, 2), (2, 1)])
      {
        'drama_id': ids[season],
        'episode_number': number,
        ...episodes[(number - 1) % episodes.length],
      },
  ]);
  return (ids[1]!, ids[2]!);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('seasons: badge, switcher, next season', (tester) async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final group = 'test-seasons-$stamp';
    final title = '[Тест] Два сезона $stamp';
    final (season1, season2) = await createFranchise(group, title, stamp);
    addTearDown(() => adminDelete('dramas', 'season_group=eq.$group'));

    app.main();
    await waitForHome(tester);

    // search finds both seasons; only the second one has the badge
    await openSearch(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).first, '$stamp');
    await pumpUntil(
        tester, () => find.byType(DramaCoverTile).evaluate().length == 2,
        reason: 'both seasons in the search results');
    expect(find.byKey(Key('season-badge-$season2')), findsOneWidget);
    expect(find.byKey(Key('season-badge-$season1')), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(Key('season-badge-$season2')),
            matching: find.text(l10n.seasonNumber(2))),
        findsOneWidget);
    expectRussianOnly('search with seasons');

    // season 1 in the player: the switcher shows both, season 1 highlighted
    await tester.tap(find.text(title));
    final chip1 = find.byKey(const Key('season-chip-1'));
    final chip2 = find.byKey(const Key('season-chip-2'));
    bool selected(Finder chip) {
      if (chip.evaluate().length != 1) {
        return false;
      }
      final box = tester.widget<Container>(
          find.descendant(of: chip, matching: find.byType(Container)).first);
      return (box.decoration as BoxDecoration).color == kAccent;
    }

    bool onePlayer() => find.byType(DramaPlayerView).evaluate().length == 1;
    await pumpUntil(tester, () => onePlayer() && selected(chip1),
        reason: 'season switcher with season 1 selected');
    expect(selected(chip2), isFalse);
    expect(find.descendant(of: chip1, matching: find.text(l10n.seasonNumber(1))),
        findsOneWidget);
    expect(find.descendant(of: chip2, matching: find.text(l10n.seasonNumber(2))),
        findsOneWidget);
    await pumpUntil(tester, anyVideoPlaying, reason: 'season 1 episode 1');
    expectRussianOnly('player with seasons');
    ModalRoute<Object?>? playerRoute() =>
        ModalRoute.of(tester.element(find.byType(DramaPlayerView)));
    final route = playerRoute();
    expect(await WakelockPlus.enabled, isTrue, reason: 'screen kept on');

    // switching opens episode 1 of season 2 in this player
    await tester.tap(chip2);
    await pumpUntil(
        tester,
        () =>
            onePlayer() &&
            selected(chip2) &&
            visible(find.text(l10n.episodeNumber(1))),
        reason: 'season 2 episode 1');
    await pumpUntil(tester, anyVideoPlaying, reason: 'season 2 playing');
    // the route was not replaced: the page below gets no "closed" signal
    // (the feed would resume its own video under the player)
    expect(playerRoute(), same(route));
    expect(route!.isCurrent, isTrue);
    // let a replaced player's dispose run if there was one: the screen
    // still stays on
    await tester.pump(const Duration(seconds: 1));
    expect(await WakelockPlus.enabled, isTrue,
        reason: 'screen kept on after switching seasons');

    // back to season 1 and to its last episode
    await tester.tap(chip1);
    await pumpUntil(tester, () => onePlayer() && selected(chip1),
        reason: 'season 1 again');
    await pumpUntil(tester, anyVideoPlaying, reason: 'season 1 playing');
    await tester.fling(find.byType(PageView).first, const Offset(0, -500), 2500);
    await tester.pump(const Duration(milliseconds: 800));
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(2))),
        reason: 'season 1 episode 2');
    await pumpUntil(tester, anyVideoPlaying, reason: 'last episode playing');
    expect(find.byKey(const Key('next-season')), findsNothing);

    // let the last episode reach its end: «Следующий сезон»
    final player = find
        .byType(VideoPlayer)
        .evaluate()
        .map((e) => (e.widget as VideoPlayer).controller)
        .firstWhere((c) => c.value.isPlaying);
    await player.seekTo(player.value.duration - const Duration(seconds: 2));
    await pumpUntil(tester, () => visible(find.byKey(const Key('next-season'))),
        reason: 'next season offer', timeout: const Duration(seconds: 60));
    expect(find.text(l10n.seasonFinished(1)), findsOneWidget);
    expect(find.text(l10n.nextSeason), findsOneWidget);
    expectRussianOnly('next season offer');
    await tester.tap(find.byKey(const Key('next-season')));
    await pumpUntil(
        tester,
        () =>
            onePlayer() &&
            selected(chip2) &&
            visible(find.text(l10n.episodeNumber(1))),
        reason: 'next season opened at episode 1');
    await pumpUntil(tester, anyVideoPlaying, reason: 'season 2 playing');
    expect(playerRoute(), same(route));

    // still one route: back leads to the search page
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(
        tester,
        () =>
            find.byType(DramaPlayerView).evaluate().isEmpty &&
            visible(find.byType(SearchPage)),
        reason: 'back to the search page');
  });
}
