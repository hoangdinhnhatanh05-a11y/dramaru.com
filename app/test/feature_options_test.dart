import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/store_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/single_unlock_modal.dart';
import 'package:phim_ngan_ai/src/theme.dart';

void main() {
  final l10n = lookupAppLocalizations(appLocale);
  final product = StoreProduct.fromJson({
    'id': 'test-coins',
    'kind': 'coins',
    'title': 'Монеты',
    'price_rub_kopecks': 100,
  });
  setUp(() {
    debugReaderModeOverride = false;
    debugFeatureOptionsOverride = const AppFeatureOptions();
  });
  tearDown(() {
    debugReaderModeOverride = null;
    debugFeatureOptionsOverride = null;
  });

  test('reader mode keeps free rewards and wallet but blocks payment calls',
      () async {
    debugReaderModeOverride = true;
    expect(dailyRewardsEnabled, isTrue);
    expect(coinWalletEnabled, isTrue);
    expect(purchasesEnabled, isFalse);
    expect(store.canBuy(product), isFalse);
    expect(await store.buy(product), PurchaseResult.failed);
    await store.loadProducts();
    expect(store.products, isEmpty);
  });

  test('purchases can be disabled without disabling rewards or coin unlocking',
      () async {
    debugFeatureOptionsOverride = const AppFeatureOptions(purchases: false);
    expect(readerMode, isFalse);
    expect(dailyRewardsEnabled, isTrue);
    expect(coinWalletEnabled, isTrue);
    expect(store.canBuy(product), isFalse);
    expect(await store.buy(product), PurchaseResult.failed);
  });

  test(
      'hiding wallet does not disable rewards; disabling rewards blocks claiming',
      () async {
    debugFeatureOptionsOverride = const AppFeatureOptions(coinWallet: false);
    expect(dailyRewardsEnabled, isTrue);
    expect(coinWalletEnabled, isFalse);
    debugFeatureOptionsOverride = const AppFeatureOptions(dailyRewards: false);
    expect(coinWalletEnabled, isTrue);
    expect(library.claimCheckin(), throwsStateError);
  });

  Widget unlockDialog(int coins) => MaterialApp(
        locale: appLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: appTheme,
        home: Scaffold(
            body: SingleUnLockModal(
          dramaMeta:
              DramaMeta.fromJson({'drama_id': 'test', 'drama_title': 'Сериал'}),
          dramaService: DramaService(dramaId: 'test'),
          order: 2,
          quote: UnlockQuote.fromJson(
              {'episode_price': 10, 'locked_count': 1, 'coins': coins}),
        )),
      );

  testWidgets('insufficient balance offers daily rewards without a top-up link',
      (tester) async {
    debugFeatureOptionsOverride = const AppFeatureOptions(purchases: false);
    await tester.pumpWidget(unlockDialog(0));
    await tester.pumpAndSettle();
    expect(find.text(l10n.unlockTopUp), findsNothing);
    expect(find.text(l10n.unlockVipHint), findsNothing);
    expect(find.text(l10n.watchWithVip), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('unlock-vip')))
            .onPressed,
        isNotNull);
    expect(find.text(l10n.earnDailyCoinsHint), findsOneWidget);
    expect(
        tester
            .widget<TextButton>(find.byKey(const Key('unlock-single')))
            .onPressed,
        isNull);
  });

  testWidgets('existing coins still unlock episodes with purchases disabled',
      (tester) async {
    debugFeatureOptionsOverride = const AppFeatureOptions(purchases: false);
    await tester.pumpWidget(unlockDialog(10));
    await tester.pumpAndSettle();
    expect(find.text(l10n.unlockThisEpisode(10)), findsOneWidget);
    expect(find.text(l10n.watchWithVip), findsOneWidget);
    expect(
        tester
            .widget<TextButton>(find.byKey(const Key('unlock-single')))
            .onPressed,
        isNotNull);
  });
}
