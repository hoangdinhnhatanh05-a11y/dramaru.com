// The home page in the ReelShort layout: header with search, tabs
// «Выбор редакции · Новинки · Топ», a genre filter, 3-column poster grid and the
// floating «Продолжить» card.
//   flutter test integration_test/home_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/pages/search_page.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_player.dart';

import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('home: tabs, poster grid, continue card', (tester) async {
    // a fresh install: nothing watched yet, so no «Продолжить» card
    await clearAppData();
    app.main();
    await waitForHome(tester);
    expect(l10n.homeTabPopular, 'Выбор редакции');
    final tabs = find.byKey(const Key('home-tabs'));
    for (final label in [l10n.homeTabPopular, l10n.homeTabNew, l10n.homeTabTop]) {
      expect(find.descendant(of: tabs, matching: find.text(label)), findsOneWidget);
    }
    // Genres are available only in the filter, never as extra sorting tabs.
    final genres = await adminRpc('get_drama_genres', {'p_limit': 12}) as List;
    expect(genres, isNotEmpty);
    expect(tester.widget<TabBar>(tabs).tabs.length, 3);
    for (final genre in genres) {
      expect(find.descendant(of: tabs, matching: find.text(genre as String)),
          findsNothing);
    }
    // three posters per row
    final posters = homePosters.hitTestable();
    final tops = posters
        .evaluate()
        .map((e) => tester.getTopLeft(find.byWidget(e.widget)).dy)
        .toList();
    expect(tops.where((y) => y == tops.first).length, 3,
        reason: 'first row has three posters');
    expect(find.byKey(const Key('continue-card')), findsNothing);
    expectRussianOnly('home');

    // «Топ»: ranked, the most viewed first
    await tester.tap(find.descendant(of: tabs, matching: find.text(l10n.homeTabTop)));
    await pumpUntil(tester, () => visible(find.text(l10n.badgeTop(1)).hitTestable()),
        reason: 'top tab with ranks');
    expect(find.text(l10n.badgeTop(2)).hitTestable(), findsOneWidget);

    // the search field opens the search page, ready to type
    await tester.tap(find.byKey(const Key('home-search')));
    await pumpUntil(tester, () => visible(find.byType(SearchPage)),
        reason: 'search page');
    final field = find.descendant(
        of: find.byType(SearchPage), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).autofocus, isTrue);
    await tester.enterText(field, 'Перерождение');
    await pumpUntil(
        tester,
        () => visible(find.descendant(
            of: find.byType(SearchPage),
            matching: find.textContaining('Перерождение и месть'))),
        reason: 'typed search finds the drama');
    await closeSearch(tester);

    // the filter button in the search field: pick a genre from «Жанры»
    final genre = genres.last as String;
    await tester.tap(find.byKey(const Key('home-filter')));
    await pumpUntil(tester, () => visible(find.byKey(Key('genre-$genre'))),
        reason: 'genre sheet');
    expect(find.text(l10n.homeGenresTitle), findsWidgets);
    expectRussianOnly('genre sheet');
    // the sheet scrolls when there are many genres
    await tester.ensureVisible(find.byKey(Key('genre-$genre')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(Key('genre-$genre')));
    await pumpUntil(tester, () => !visible(find.byKey(const Key('genre-sheet'))),
        reason: 'sheet closed');
    // Applying a filter retains the sort and never adds a genre tab.
    expect(tester.widget<TabBar>(tabs).tabs.length, 3);
    expect(find.descendant(of: tabs, matching: find.text(genre)), findsNothing);
    await pumpUntil(tester, () {
      final shown = homePosters.hitTestable().evaluate();
      return shown.isNotEmpty &&
          tester.widget<TabBar>(tabs).controller!.index == 2;
    }, reason: 'filtered top tab loaded');
    final tagged = await adminRpc(
        'get_drama_catalog', {'p_tag': genre, 'p_page_size': 60}) as List;
    final taggedIds = {for (final d in tagged) d['drama_id'] as String};
    for (final e in homePosters.hitTestable().evaluate()) {
      final id = (e.widget.key as ValueKey<String>)
          .value
          .substring('home-poster-'.length);
      expect(taggedIds, contains(id), reason: 'poster of genre $genre');
    }
    // «Все сериалы» clears the filter without changing the sort.
    await tester.tap(find.byKey(const Key('home-filter')));
    await pumpUntil(tester, () => visible(find.byKey(const Key('genre-all'))),
        reason: 'genre sheet again');
    await tester.tap(find.byKey(const Key('genre-all')));
    await pumpUntil(
        tester, () => !visible(find.byKey(const Key('genre-sheet'))),
        reason: 'genre filter cleared');
    expect(tester.widget<TabBar>(tabs).controller!.index, 2);
    await tester.pump(const Duration(seconds: 1));

    // a poster opens the player; back on home the card offers to continue
    final first = homePosters.hitTestable().first;
    final key = tester.widget(first).key as ValueKey<String>;
    final dramaId = key.value.substring('home-poster-'.length);
    final title = (await adminSelect('dramas?select=title&id=eq.$dramaId'))
        .single['title'] as String;
    await tester.tap(first);
    await pumpUntil(tester, anyVideoPlaying, reason: 'poster opens the player');
    // let progress be saved (every 10 s and on close)
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, () => find.byType(DramaPlayerView).evaluate().isEmpty,
        reason: 'back home');
    final card = find.byKey(const Key('continue-card'));
    await pumpUntil(tester, () => visible(card), reason: 'continue card');
    expect(find.descendant(of: card, matching: find.text(title)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text(l10n.homeContinue)),
        findsOneWidget);
    expectRussianOnly('home with continue card');

    // tapping the card resumes that series
    await tester.tap(find.descendant(of: card, matching: find.text(title)));
    await pumpUntil(tester, anyVideoPlaying, reason: 'card resumes the series');
    await tester.tap(find.byKey(const Key('player-back')));
    await pumpUntil(tester, () => find.byType(DramaPlayerView).evaluate().isEmpty,
        reason: 'back home again');
    // taps are ignored until the player has slid away
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsOneWidget);

    // ✕ hides it
    await tester.tap(find.byKey(const Key('continue-card-close')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsNothing);
  });
}
