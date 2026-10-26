import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/drama_finished.dart';

void main() {
  final l10n = lookupAppLocalizations(appLocale);
  final current =
      DramaMeta(dramaId: 'watched', dramaTitle: 'Просмотренный сериал');
  final related = DramaMeta(
      dramaId: 'next',
      dramaTitle: 'Следующая история',
      dramaLength: 8,
      ageRating: 16);
  DramaMeta? selected;
  var replays = 0;
  var closes = 0;
  setUp(() {
    selected = null;
    replays = 0;
    closes = 0;
  });

  Future<void> show(
      WidgetTester tester, Future<List<DramaMeta>> Function() load,
      {double textScale = 1}) async {
    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: appTheme,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!),
      home: Scaffold(
          body: Stack(fit: StackFit.expand, children: [
        const Text('OLD PLAYER CONTROLS'),
        DramaFinishedPanel(
          drama: current,
          loadRecommendations: load,
          onSelected: (drama) => selected = drama,
          onReplay: () => replays++,
          onClose: () => closes++,
        ),
      ])),
    ));
    await tester.pump();
  }

  testWidgets(
      'completion stays visible while loading; replay and close remain available',
      (tester) async {
    final pending = Completer<List<DramaMeta>>();
    await show(tester, () => pending.future);
    expect(find.text(l10n.dramaFinished), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byKey(const Key('finished-replay')));
    await tester.tap(find.byKey(const Key('finished-close')));
    expect(replays, 1);
    expect(closes, 1);
    pending.complete([]);
    await tester.pumpAndSettle();
  });

  testWidgets('screen readers only see the ending, not covered player controls',
      (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await show(tester, () async => []);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('OLD PLAYER CONTROLS'), findsNothing);
      expect(find.bySemanticsLabel(l10n.dramaFinished), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('related cards open the selected drama with its age badge',
      (tester) async {
    await show(tester, () async => [related]);
    await tester.pumpAndSettle();
    expect(find.text(l10n.relatedDramas), findsOneWidget);
    expect(find.text(l10n.ageRatingMark(16)), findsOneWidget);
    final card = find.byKey(const Key('related-drama-next'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    expect(selected, same(related));
    expect(find.text(current.dramaTitle!), findsOneWidget);
  });

  testWidgets('empty catalog offers replay without fake recommendations',
      (tester) async {
    await show(tester, () async => []);
    await tester.pumpAndSettle();
    expect(find.text(l10n.relatedDramasEmpty), findsOneWidget);
    expect(find.text(l10n.relatedDramas), findsNothing);
    expect(find.byKey(const Key('finished-replay')), findsOneWidget);
  });

  testWidgets('failed recommendations retry without losing the ending',
      (tester) async {
    var calls = 0;
    await show(tester, () async {
      if (++calls == 1) throw StateError('offline');
      return [related];
    });
    await tester.pumpAndSettle();
    expect(find.text(l10n.dramaFinished), findsOneWidget);
    expect(find.text(l10n.relatedDramasFailed), findsOneWidget);
    await tester.tap(find.byKey(const Key('finished-retry')));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.byKey(const Key('related-drama-next')), findsOneWidget);
  });

  testWidgets(
      'small portrait screen and large text can scroll through recommendations',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, () async => [related, related, related], textScale: 1.8);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
