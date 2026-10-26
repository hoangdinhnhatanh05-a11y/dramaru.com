// The player while an episode is paused: title, «Серия N из M · genres», the
// start of the synopsis and «Подробнее». The details show the poster, the
// full information and then «Похожие сериалы»; «Смотреть» plays again and a
// related drama opens in a new player, back returns to the paused one.
//   flutter test integration_test/paused_info_test.dart -d <simulator> \
//     --dart-define-from-file=env/local.json \
//     --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//       | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_player.dart';

import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('paused player: info, details, related dramas', (tester) async {
    final drama = (await adminSelect(
            'dramas?select=id,title,description,tags'
            '&title=ilike.*${Uri.encodeQueryComponent('Перерождение и месть')}*&limit=1'))
        .single;
    final episodes = await adminSelect(
        'episodes?select=id&drama_id=eq.${drama['id']}');
    final title = drama['title'] as String;
    final description = (drama['description'] as String).trim();

    app.main();
    await waitForHome(tester);
    await openDramaBySearch(tester, 'Перерождение и месть');
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode playing');
    final info = find.byKey(const Key('paused-info'));
    expect(info, findsNothing);

    Future<void> pause() async {
      await tester.tapAt(const Offset(200, 260));
      await pumpUntil(tester, () => visible(info.hitTestable()),
          reason: 'paused info');
      expect(anyVideoPlaying(), isFalse);
    }

    // paused: title, «Серия 1 из 12 · Перерождение · Месть», synopsis start
    await pause();
    Finder inInfo(Finder f) => find.descendant(of: info, matching: f);
    expect(inInfo(find.text(title)), findsOneWidget);
    expect(
        inInfo(find.textContaining(
            '${l10n.episodeOfTotal(1, episodes.length)} · ${(drama['tags'] as List).first}')),
        findsOneWidget);
    expect(inInfo(find.text(description)), findsOneWidget);
    expect(inInfo(find.text(l10n.relatedDramas)), findsNothing);
    expect(inInfo(find.text(l10n.dramaDetails)), findsOneWidget);
    expectRussianOnly('paused player');

    // «Подробнее»: poster, full information, then «Похожие сериалы»
    final details = find.byKey(const Key('drama-details'));
    Future<void> openDetails() async {
      await tester.tap(find.byKey(const Key('paused-info-details')));
      await pumpUntil(tester, () => visible(details.hitTestable()),
          reason: 'drama details');
    }

    await openDetails();
    Finder inDetails(Finder f) => find.descendant(of: details, matching: f);
    expect(inDetails(find.text(title)), findsOneWidget);
    expect(inDetails(find.text(description)), findsOneWidget);
    expect(inDetails(find.text(l10n.episodesCount(episodes.length))),
        findsOneWidget);
    expect(inDetails(find.byType(Image)), findsWidgets);
    final related = find.descendant(
        of: find.byKey(const Key('related-dramas')),
        matching: find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('related-')));
    await pumpUntil(tester, () => related.evaluate().length >= 6,
        reason: 'related dramas, topped up to at least six');
    expect(find.byKey(Key('related-${drama['id']}')), findsNothing,
        reason: 'not the drama on screen');
    // the synopsis comes before the related dramas
    expect(
        tester.getTopLeft(inDetails(find.text(description))).dy <
            tester.getTopLeft(inDetails(find.text(l10n.relatedDramas))).dy,
        isTrue);
    expect(anyVideoPlaying(), isFalse, reason: 'still paused under the sheet');
    expectRussianOnly('drama details');

    // «Смотреть» closes the details and plays again
    await tester.tap(find.byKey(const Key('drama-details-watch')));
    await pumpUntil(tester, anyVideoPlaying, reason: 'playing after Смотреть');
    await pumpUntil(tester, () => !visible(info), reason: 'panel hidden');

    // a related drama opens in a new player; back returns to the paused one
    await pause();
    await openDetails();
    await pumpUntil(tester, () => visible(related), reason: 'related again');
    await tester.ensureVisible(related.first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(related.first);
    await pumpUntil(
        tester, () => find.byType(DramaPlayerView).evaluate().length == 2,
        reason: 'related drama player');
    await pumpUntil(tester, anyVideoPlaying, reason: 'related drama playing');
    await tester.tap(find.byKey(const Key('player-back')).hitTestable().first);
    await pumpUntil(
        tester, () => find.byType(DramaPlayerView).evaluate().length == 1,
        reason: 'back to the paused drama');
    await tester.pump(const Duration(seconds: 1));
    expect(info.hitTestable(), findsOneWidget);
    expect(anyVideoPlaying(), isFalse);

    // tapping the picture plays and hides the panel
    await tester.tapAt(const Offset(200, 200));
    await pumpUntil(tester, anyVideoPlaying, reason: 'playing again');
    await pumpUntil(tester, () => !visible(info), reason: 'panel hidden');
  });
}
