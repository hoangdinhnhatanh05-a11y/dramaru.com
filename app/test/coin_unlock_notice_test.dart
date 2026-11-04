import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/widgets/coin_unlock_notice.dart';

void main() {
  final l10n = lookupAppLocalizations(appLocale);
  UnlockQuote quote({int price = 10, int balance = 110}) =>
      UnlockQuote.fromJson({
        'episode_price': price,
        'coins': balance,
        'locked_count': 1,
      });
  setUp(() =>
      debugFeatureOptionsOverride = const AppFeatureOptions(purchases: false));
  tearDown(() => debugFeatureOptionsOverride = null);

  Future<void> show(
    WidgetTester tester, {
    Future<UnlockQuote> Function()? load,
    Future<void> Function(UnlockQuote)? unlock,
    VoidCallback? vip,
    VoidCallback? signIn,
    bool guest = false,
  }) async {
    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: CoinUnlockNotice(
        order: 3,
        needsSignIn: guest,
        loadQuote: load ?? () async => quote(),
        onUnlock: unlock ?? (_) async {},
        onVip: vip ?? () {},
        onSignIn: signIn ?? () {},
      )),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('price is visible; only an explicit tap requests one unlock',
      (tester) async {
    final pending = Completer<void>();
    final prices = <int>[];
    await show(tester, unlock: (value) async {
      prices.add(value.episodePrice);
      await pending.future;
    });
    expect(find.text(l10n.unlockThisEpisode(10)), findsOneWidget);
    expect(find.text(l10n.unlockBalance(110)), findsOneWidget);
    expect(prices, isEmpty);
    final button = find.byKey(const Key('coin-unlock-open'));
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(prices, [10]);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(find.byType(Dialog), findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('VIP and guest sign-in never spend coins', (tester) async {
    var spends = 0, vip = 0, signIns = 0;
    await show(tester,
        guest: true,
        load: () async => throw StateError('Guests need no wallet quote'),
        unlock: (_) async => spends++,
        vip: () => vip++,
        signIn: () => signIns++);
    await tester.tap(find.byKey(const Key('coin-unlock-open')));
    await tester.tap(find.byKey(const Key('vip-access-open')));
    expect(signIns, 1);
    expect(vip, 1);
    expect(spends, 0);
    expect(find.text(l10n.unlockBalance(110)), findsNothing);
  });

  testWidgets(
      'failed quote retries without spending; insufficient balance stays blocked',
      (tester) async {
    var loads = 0, spends = 0;
    await show(tester,
        load: () async {
          if (++loads == 1) throw StateError('offline');
          return quote(balance: 3);
        },
        unlock: (_) async => spends++);
    final button = find.byKey(const Key('coin-unlock-open'));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.tap(find.byKey(const Key('unlock-quote-retry')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.unlockBalance(3)), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(spends, 0);
  });

  testWidgets(
      'a changed price requires another tap at the newly displayed amount',
      (tester) async {
    var price = 10;
    final prices = <int>[];
    await show(tester,
        load: () async => quote(price: price),
        unlock: (value) async {
          prices.add(value.episodePrice);
          price = 20;
        });
    await tester.tap(find.byKey(const Key('coin-unlock-open')));
    await tester.pumpAndSettle();
    expect(prices, [10]);
    expect(find.text(l10n.unlockThisEpisode(20)), findsOneWidget);
    await tester.tap(find.byKey(const Key('coin-unlock-open')));
    await tester.pumpAndSettle();
    expect(prices, [10, 20]);
  });
}
