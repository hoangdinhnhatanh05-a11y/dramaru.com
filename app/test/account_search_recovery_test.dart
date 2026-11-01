import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/pages/my_list_page.dart';
import 'package:phim_ngan_ai/src/pages/search_page.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';

Widget app(Widget child) => MaterialApp(
    locale: appLocale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child));
void main() {
  testWidgets(
      'account switch removes the previous list before the new request completes',
      (t) async {
    final owner = ValueNotifier<String?>('A');
    final next = Completer<(List<ContinueItem>, List<DramaMeta>)>();
    await t.pumpWidget(app(MyListPage(
        identity: owner,
        loadData: () async => owner.value == 'A'
            ? (
                <ContinueItem>[],
                [DramaMeta(dramaTitle: 'A private series', dramaId: 'A')]
              )
            : await next.future)));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).first, const Offset(0, -500));
    await t.pumpAndSettle();
    expect(find.text('A private series'), findsOneWidget);
    owner.value = 'B';
    await t.pump();
    expect(find.text('A private series'), findsNothing);
    next.complete((<ContinueItem>[], <DramaMeta>[]));
    await t.pumpAndSettle();
    expect(find.text('A private series'), findsNothing);
    await t.pumpWidget(const SizedBox());
    owner.dispose();
  });
  testWidgets(
      'failed search has a retry and clearing the query discards late results',
      (t) async {
    var failed = true;
    final pending = Completer<List<DramaMeta>>();
    await t.pumpWidget(app(SearchPage(search: (q) async {
      if (failed) throw StateError('offline');
      return pending.future;
    })));
    await t.enterText(find.byType(TextField), 'film');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    final text = lookupAppLocalizations(appLocale);
    expect(find.text(text.retry), findsOneWidget);
    failed = false;
    await t.tap(find.text(text.retry));
    await t.pump();
    await t.enterText(find.byType(TextField), '');
    await t.pump(const Duration(milliseconds: 400));
    pending.complete([DramaMeta(dramaTitle: 'Stale result')]);
    await t.pumpAndSettle();
    expect(find.text('Stale result'), findsNothing);
    expect(find.text(text.searchPrompt), findsOneWidget);
  });
}
