import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:intl/intl.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/store_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// "Монеты и VIP": coin packs and VIP plans, sold for rubles through T-Kassa
// (default) or through App Store / Google Play. Never shown in reader mode.
class StorePage extends StatefulWidget {
  const StorePage({super.key});

  static const routeName = '/store';

  @override
  State<StorePage> createState() => _StorePageState();
}

class _StorePageState extends State<StorePage> {
  @override
  void initState() {
    super.initState();
    store.init();
    store.loadProducts();
    // payments confirmed after the viewer stopped waiting show up here
    account.refreshWallet().catchError((_) {});
  }

  Future<bool> _saveAccount() async {
    final saved = await showAccountSheet(context, AccountSheetMode.save,
        reason: context.l10n.storeSaveAccountReason);
    return saved == true && !account.isAnonymous && mounted;
  }

  Future<void> _buy(StoreProduct product) async {
    final l10n = context.l10n;
    if (!store.canBuy(product)) {
      Fluttertoast.showToast(msg: l10n.storeProductUnavailable);
      return;
    }
    if (store.requiresAccount && account.isAnonymous && !await _saveAccount()) {
      return;
    }
    if (!mounted) {
      return;
    }
    context.loaderOverlay.show();
    var waitingDialog = false;
    final result = await store.buy(product, onPaymentPage: () {
      if (!mounted) {
        return;
      }
      context.loaderOverlay.hide();
      waitingDialog = true;
      showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) => const _PaymentWaitingDialog());
    });
    if (!mounted) {
      return;
    }
    if (waitingDialog) {
      // the dialog never closes itself, so this pops exactly it
      Navigator.of(context, rootNavigator: true).pop();
    }
    context.loaderOverlay.hide();
    if (result == PurchaseResult.accountRequired) {
      if (await _saveAccount()) {
        await _buy(product);
      }
      return;
    }
    final message = switch (result) {
      PurchaseResult.success => product.isVip
          ? l10n.purchaseVipActivated(product.title)
          : l10n.purchaseCoinsCredited(product.coins + product.bonusCoins),
      PurchaseResult.pending => l10n.purchasePending,
      PurchaseResult.failed => l10n.purchaseFailed,
      PurchaseResult.tooManyOrders => l10n.purchaseTooManyOrders,
      PurchaseResult.unavailable => l10n.purchaseUnavailable,
      PurchaseResult.canceled || PurchaseResult.accountRequired => null,
    };
    if (message != null) {
      Fluttertoast.showToast(
          msg: message,
          gravity: ToastGravity.CENTER,
          toastLength: result == PurchaseResult.pending
              ? Toast.LENGTH_LONG
              : Toast.LENGTH_SHORT);
    }
    if (result == PurchaseResult.success && Navigator.canPop(context)) {
      // back to the episode the viewer wanted to unlock
      final returnAfterBuy =
          ModalRoute.of(context)?.settings.arguments == 'unlock';
      if (returnAfterBuy) {
        Navigator.pop(context, true);
      }
    }
  }

  Future<void> _restore() async {
    final l10n = context.l10n;
    context.loaderOverlay.show();
    try {
      await store.restore();
      Fluttertoast.showToast(msg: l10n.purchasesRestored);
    } catch (e) {
      Fluttertoast.showToast(msg: l10n.purchasesRestoreFailed);
    } finally {
      if (mounted) {
        context.loaderOverlay.hide();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.storeTitle)),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, account]),
        builder: (context, child) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _balanceCard(),
              if (store.devPurchases) _Notice(l10n.storeDevNotice),
              if (store.usesStoreBilling &&
                  !store.loading &&
                  !store.storeAvailable)
                _Notice(l10n.storeUnavailable),
              if (store.loading && store.products.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (store.vipPlans.isNotEmpty) ...[
                _SectionTitle(
                    l10n.storeVipSection, l10n.storeVipSectionHint),
                for (final plan in store.vipPlans)
                  _VipPlanCard(plan: plan, onTap: () => _buy(plan)),
              ],
              if (store.coinPacks.isNotEmpty) ...[
                _SectionTitle(
                    l10n.storeCoinsSection, l10n.storeCoinsSectionHint),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.25,
                  children: [
                    for (final pack in store.coinPacks)
                      _CoinPackCard(pack: pack, onTap: () => _buy(pack)),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              if (store.usesStoreBilling)
                Center(
                  child: TextButton(
                      onPressed: _restore,
                      child: Text(l10n.menuRestorePurchases)),
                ),
              store.usesStoreBilling
                  ? const _LegalText()
                  : const _RubLegalText(),
            ],
          );
        },
      ),
    );
  }

  Widget _balanceCard() {
    final l10n = context.l10n;
    final vipText = account.isVip
        ? l10n.storeVipUntil(account.vipUntil!)
        : l10n.storeNoVip;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
            colors: [Color(0xFF3A1C2C), Color(0xFF1E1A2E)]),
      ),
      child: Row(children: [
        const Icon(Icons.monetization_on, color: kGold, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l10n.storeBalance, style: const TextStyle(color: kMuted)),
            Text(l10n.coins(account.coins),
                key: const Key('store-balance'),
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
          ]),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: account.isVip ? kVipGold : Colors.white12,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(vipText,
              key: const Key('store-vip'),
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: account.isVip ? Colors.black87 : Colors.white70)),
        ),
      ]),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, this.subtitle);

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        Text(subtitle, style: const TextStyle(color: kMuted, fontSize: 13)),
      ]),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration:
          BoxDecoration(color: kAccent, borderRadius: BorderRadius.circular(6)),
      child: Text(text,
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white)),
    );
  }
}

class _VipPlanCard extends StatelessWidget {
  const _VipPlanCard({required this.plan, required this.onTap});

  final StoreProduct plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kVipGold.withOpacity(0.6)),
          gradient: LinearGradient(colors: [
            kVipGold.withOpacity(0.16),
            kVipGold.withOpacity(0.04),
          ]),
        ),
        child: Row(children: [
          const Icon(Icons.workspace_premium, color: kVipGold, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(plan.title,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    if (plan.badge != null) _Badge(plan.badge!),
                  ]),
              const SizedBox(height: 2),
              Text(plan.description,
                  style: const TextStyle(color: kMuted, fontSize: 12)),
            ]),
          ),
          const SizedBox(width: 10),
          Text(plan.price,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.bold, color: kVipGold)),
        ]),
      ),
    );
  }
}

class _CoinPackCard extends StatelessWidget {
  const _CoinPackCard({required this.pack, required this.onTap});

  final StoreProduct pack;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: kSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white10),
        ),
        // the badge ("Популярный"...) gets its own line: next to the amount
        // there is no room for the Russian words
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(children: [
              const Icon(Icons.monetization_on, color: kGold, size: 22),
              const SizedBox(width: 6),
              Text(NumberFormat.decimalPattern().format(pack.coins),
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold)),
            ]),
            Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pack.badge != null) ...[
                    _Badge(pack.badge!),
                    const SizedBox(height: 4),
                  ],
                  Text(
                      pack.bonusCoins > 0
                          ? context.l10n.storeBonusCoins(pack.bonusCoins)
                          : ' ',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kAccent, fontSize: 12)),
                ]),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: kAccent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(pack.price,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: Colors.amber.withOpacity(0.12),
          borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: const TextStyle(fontSize: 13)),
    );
  }
}

// Subscription disclosure Apple requires next to auto-renewing plans.
class _LegalText extends StatelessWidget {
  const _LegalText();

  @override
  Widget build(BuildContext context) {
    Widget link(String label, String url) => TextButton(
          onPressed: () =>
              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          child: Text(label, style: const TextStyle(fontSize: 12)),
        );
    final l10n = context.l10n;
    return Column(children: [
      Text(
        l10n.storeIapLegal,
        style: const TextStyle(color: kMuted, fontSize: 11, height: 1.5),
        textAlign: TextAlign.center,
      ),
      Wrap(alignment: WrapAlignment.center, children: [
        link(l10n.termsOfUse, termsUrl),
        link(l10n.privacyPolicy, privacyUrl),
      ]),
    ]);
  }
}

// Shown while the T-Bank payment page is open (or was just closed).
class _PaymentWaitingDialog extends StatelessWidget {
  const _PaymentWaitingDialog();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: false,
      // the back button means "stop waiting"; the store page closes us
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          store.stopWaitingForPayment();
        }
      },
      child: AlertDialog(
        title: Text(l10n.paymentWaitingTitle),
        content: Row(children: [
          const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              l10n.paymentWaitingBody,
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: store.stopWaitingForPayment,
              child: Text(l10n.close)),
          TextButton(
              onPressed: store.checkPaymentNow,
              child: Text(l10n.paymentCheck)),
        ],
      ),
    );
  }
}

// Ruble payments: T-Bank page, 54-FZ receipt by email, VIP passes do not
// renew by themselves.
class _RubLegalText extends StatelessWidget {
  const _RubLegalText();

  @override
  Widget build(BuildContext context) {
    Widget link(String label, String url) => TextButton(
          onPressed: () =>
              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          child: Text(label, style: const TextStyle(fontSize: 12)),
        );
    final l10n = context.l10n;
    return Column(children: [
      Text(
        l10n.storeRubLegal,
        style: const TextStyle(color: kMuted, fontSize: 11, height: 1.5),
        textAlign: TextAlign.center,
      ),
      Wrap(alignment: WrapAlignment.center, children: [
        link(l10n.offer, termsUrl),
        link(l10n.privacyPolicy, privacyUrl),
      ]),
    ]);
  }
}
