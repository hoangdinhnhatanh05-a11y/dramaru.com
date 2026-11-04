import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:intl/intl.dart';
import 'package:logger/logger.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

Logger _logger = Logger();

// "499 ₽", "1 190 ₽", "99,50 ₽"
String formatRub(int kopecks) => NumberFormat.currency(
        locale: 'ru', symbol: '₽', decimalDigits: kopecks % 100 == 0 ? 0 : 2)
    .format(kopecks / 100);

// A coin pack or VIP plan from the store_products table. With In-App
// Purchase it is joined with the price the App Store / Google Play shows in
// the viewer's country; with T-Kassa the price in rubles comes from the table.
class StoreProduct {
  StoreProduct.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        kind = json['kind'] as String,
        title = json['title'] as String,
        description = json['description'] as String? ?? '',
        coins = json['coins'] as int? ?? 0,
        bonusCoins = json['bonus_coins'] as int? ?? 0,
        vipDays = json['vip_days'] as int? ?? 0,
        isSubscription = json['is_subscription'] as bool? ?? false,
        priceLabel = json['price_label'] as String?,
        priceRubKopecks = json['price_rub_kopecks'] as int?,
        badge = json['badge'] as String?;

  final String id;
  final String kind;
  final String title;
  final String description;
  final int coins;
  final int bonusCoins;
  final int vipDays;
  final bool isSubscription;
  final String? priceLabel;
  // null = not sold for rubles
  final int? priceRubKopecks;
  final String? badge;

  ProductDetails? details;

  bool get isVip => kind == 'vip';

  String get price {
    if (paymentProvider == PaymentProvider.iap) {
      return details?.price ?? priceLabel ?? '';
    }
    final kopecks = priceRubKopecks;
    return kopecks != null ? formatRub(kopecks) : (priceLabel ?? '');
  }
}

enum PurchaseResult {
  success,
  canceled,
  // paid but not confirmed yet: the server credits it when the bank or the
  // store confirms
  pending,
  failed,
  // T-Kassa: the account must be saved with an email first (receipt, and
  // purchases must survive a phone change)
  accountRequired,
  tooManyOrders,
  // payment service or network down
  unavailable,
}

// Buying never credits anything in the app; the server does it after
// checking the payment:
//   tkassa - tkassa-init creates an order and a T-Bank payment page, opened
//            in an in-app browser view; T-Bank notifies tkassa-notify, and
//            the app polls the order (get_payment_order) until it is paid
//   iap    - Apple/Google In-App Purchase, then iap-verify checks the receipt
//            with the store
//   dev    - straight to iap-verify (local backend in dev mode)
// Nothing here is used in reader mode (iOS).
class _Store extends ChangeNotifier {
  // the payment page is usually done within a few minutes; after that the
  // order may still be confirmed later and is credited by the server
  static const paymentTimeout = Duration(minutes: 10);
  static const _pollEvery = Duration(seconds: 3);

  static const _billingChannel = MethodChannel('dramaru/store_billing');
  Future<void>? _billingEnabled;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  bool _listening = false;
  final Map<String, Completer<PurchaseResult>> _waiting = {};
  _PaymentWait? _paymentWait;

  List<StoreProduct> products = [];
  bool storeAvailable = false;
  bool loading = false;

  List<StoreProduct> get coinPacks =>
      products.where((p) => p.kind == 'coins').toList();

  List<StoreProduct> get vipPlans => products.where((p) => p.isVip).toList();

  PaymentProvider get provider => paymentProvider;

  bool get devPurchases => provider == PaymentProvider.dev;

  bool get usesStoreBilling => provider == PaymentProvider.iap;

  // T-Kassa sends the 54-FZ receipt to the account email
  bool get requiresAccount => true;

  // StoreKit / Google Play Billing exist only with PAYMENT_PROVIDER=iap:
  // nothing else touches InAppPurchase. On iOS the plugin itself is
  // registered only now (AppDelegate.swift holds it back), so tkassa and dev
  // builds never start StoreKit.
  Future<InAppPurchase> _iap() async {
    if (!usesStoreBilling || !purchasesEnabled) {
      throw StateError(
          'In-App Purchase is used only with PAYMENT_PROVIDER=iap');
    }
    if (Platform.isIOS) {
      await (_billingEnabled ??= _billingChannel
          .invokeMethod<void>('enable')
          .catchError((Object e) => _logger.e('enable StoreKit failed: $e')));
    }
    return InAppPurchase.instance;
  }

  // listens for App Store / Google Play transactions (renewals, purchases
  // finished while the app was closed); only with In-App Purchase
  void init() {
    if (!usesStoreBilling || !purchasesEnabled || _listening) {
      return;
    }
    _listening = true;
    _iap().then((iap) {
      _subscription = iap.purchaseStream.listen(_onPurchases,
          onError: (Object e) => _logger.e('purchase stream error: $e'));
    }).catchError((Object e) {
      _listening = false;
      _logger.e('purchase stream failed: $e');
    });
  }

  Future<void> loadProducts() async {
    if (!purchasesEnabled) {
      products = [];
      storeAvailable = false;
      loading = false;
      notifyListeners();
      return;
    }
    loading = true;
    notifyListeners();
    try {
      final rows = await Supabase.instance.client
          .from('store_products')
          .select()
          .order('sort_order', ascending: true);
      products = rows.map(StoreProduct.fromJson).toList();
      if (provider == PaymentProvider.tkassa) {
        // packs without a ruble price are not sold through T-Kassa
        products = products.where((p) => p.priceRubKopecks != null).toList();
      }
      if (usesStoreBilling) {
        final iap = await _iap();
        storeAvailable = await iap.isAvailable();
        if (storeAvailable) {
          final response =
              await iap.queryProductDetails(products.map((p) => p.id).toSet());
          for (final details in response.productDetails) {
            for (final p in products.where((p) => p.id == details.id)) {
              p.details = details;
            }
          }
          if (response.notFoundIDs.isNotEmpty) {
            _logger.w('products missing in store: ${response.notFoundIDs}');
          }
        }
      }
    } catch (e) {
      _logger.e('load products failed: $e');
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  bool canBuy(StoreProduct product) =>
      purchasesEnabled &&
      (switch (provider) {
        PaymentProvider.tkassa => product.priceRubKopecks != null,
        PaymentProvider.iap => product.details != null,
        PaymentProvider.dev => true,
      });

  // [onPaymentPage] runs right before the T-Bank payment page opens; the
  // returned future then completes once the order is paid, failed, the
  // viewer stops waiting (stopWaitingForPayment) or [paymentTimeout] passes.
  Future<PurchaseResult> buy(StoreProduct product,
      {VoidCallback? onPaymentPage}) async {
    if (!purchasesEnabled) {
      return PurchaseResult.failed;
    }
    if (!account.isRegistered) return PurchaseResult.accountRequired;
    switch (provider) {
      case PaymentProvider.tkassa:
        return _tkassaBuy(product, onPaymentPage);
      case PaymentProvider.dev:
        return _devBuy(product);
      case PaymentProvider.iap:
        return _iapBuy(product);
    }
  }

  bool get waitingForPayment => _paymentWait != null;

  // "Проверить оплату": ask T-Bank about the open order right away
  void checkPaymentNow() => _paymentWait?.wake(askBank: true);

  // the viewer closed the waiting dialog; a later payment is still credited
  void stopWaitingForPayment() => _paymentWait?.stop();

  Future<PurchaseResult> _tkassaBuy(
      StoreProduct product, VoidCallback? onPaymentPage) async {
    final Map<String, dynamic> data;
    try {
      final res = await Supabase.instance.client.functions
          .invoke('tkassa-init', body: {'productId': product.id});
      data = Map<String, dynamic>.from(res.data as Map);
    } on FunctionException catch (e) {
      return _tkassaError(e);
    } catch (e) {
      _logger.e('tkassa init failed: $e');
      return PurchaseResult.unavailable;
    }
    final orderId = data['orderId'] as String;
    // local backend with TKASSA_DEV_AUTOCONFIRM: already paid
    final settled = _orderResult(data['status'] as String?);
    if (settled != null) {
      await account.refreshWallet();
      return settled;
    }
    final paymentUrl = data['paymentUrl'] as String?;
    if (paymentUrl == null) {
      return PurchaseResult.failed;
    }
    onPaymentPage?.call();
    final wait = _PaymentWait();
    _paymentWait = wait;
    notifyListeners();
    try {
      if (!await _openPaymentPage(Uri.parse(paymentUrl))) {
        return PurchaseResult.failed;
      }
      final result = await _waitForPayment(orderId, wait);
      await _closePaymentPage();
      return result;
    } finally {
      _paymentWait = null;
      notifyListeners();
    }
  }

  Future<bool> _openPaymentPage(Uri url) async {
    try {
      // Custom Tabs on Android, SFSafariViewController on iOS
      if (await launchUrl(url, mode: LaunchMode.inAppBrowserView)) {
        return true;
      }
    } catch (e) {
      _logger.w('in-app browser view failed: $e');
    }
    try {
      return await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      _logger.e('open payment page failed: $e');
      return false;
    }
  }

  // iOS: dismiss the payment page once the result is known (Android Custom
  // Tabs cannot be closed by the app; the viewer is back by then anyway)
  Future<void> _closePaymentPage() async {
    try {
      if (await supportsCloseForLaunchMode(LaunchMode.inAppBrowserView)) {
        await closeInAppWebView();
      }
    } catch (e) {
      _logger.w('close payment page failed: $e');
    }
  }

  // Polls the order until T-Bank's verdict reaches the server. Coming back
  // to the app (closing the payment page) or tapping "Проверить оплату"
  // checks at once and also asks T-Bank directly, in case its notification
  // is late.
  Future<PurchaseResult> _waitForPayment(
      String orderId, _PaymentWait wait) async {
    final lifecycle =
        AppLifecycleListener(onResume: () => wait.wake(askBank: true));
    try {
      final deadline = DateTime.now().add(paymentTimeout);
      var round = 0;
      while (!wait.stopped && DateTime.now().isBefore(deadline)) {
        final askBank = await wait.sleep(_pollEvery);
        if (wait.stopped) {
          break;
        }
        round++;
        final status =
            await _orderStatus(orderId, askBank: askBank || round % 10 == 0);
        final result = _orderResult(status);
        if (result != null) {
          await account.refreshWallet();
          return result;
        }
      }
      return PurchaseResult.pending;
    } finally {
      lifecycle.dispose();
    }
  }

  Future<String?> _orderStatus(String orderId, {required bool askBank}) async {
    try {
      final client = Supabase.instance.client;
      if (askBank) {
        final res = await client.functions.invoke('tkassa-init',
            body: {'action': 'check', 'orderId': orderId});
        return (res.data as Map)['status'] as String?;
      }
      final order = await client
          .rpc('get_payment_order', params: {'p_order_id': orderId});
      return order is Map ? order['status'] as String? : null;
    } catch (e) {
      // offline for a moment: try again on the next round
      _logger.w('payment status failed: $e');
      return null;
    }
  }

  // null while the order is still open
  PurchaseResult? _orderResult(String? status) => switch (status) {
        'paid' => PurchaseResult.success,
        'canceled' => PurchaseResult.canceled,
        'failed' || 'refunded' => PurchaseResult.failed,
        // money taken but the data did not match: checked by hand
        'review' => PurchaseResult.pending,
        _ => null,
      };

  PurchaseResult _tkassaError(FunctionException e) {
    final details = e.details;
    final code = details is Map ? details['error'] : null;
    _logger.e('tkassa init failed: ${e.status} $code');
    return switch (code) {
      'ACCOUNT_REQUIRED' ||
      'CONTACT_REQUIRED' =>
        PurchaseResult.accountRequired,
      'TOO_MANY_ORDERS' => PurchaseResult.tooManyOrders,
      'PRODUCT_NOT_FOUND' || 'BAD_REQUEST' => PurchaseResult.failed,
      _ => PurchaseResult.unavailable,
    };
  }

  Future<PurchaseResult> _iapBuy(StoreProduct product) async {
    final details = product.details;
    if (details == null) {
      return PurchaseResult.failed;
    }
    final completer = Completer<PurchaseResult>();
    _waiting[product.id] = completer;
    // ties the purchase to this account: appAccountToken on iOS,
    // obfuscatedAccountId on Android, checked again by the server
    final param = PurchaseParam(
        productDetails: details, applicationUserName: account.userId);
    try {
      final iap = await _iap();
      final started = product.isVip
          ? await iap.buyNonConsumable(purchaseParam: param)
          : await iap.buyConsumable(purchaseParam: param);
      if (!started) {
        _waiting.remove(product.id);
        return PurchaseResult.failed;
      }
    } catch (e) {
      _logger.e('buy failed: $e');
      _waiting.remove(product.id);
      return PurchaseResult.failed;
    }
    return completer.future;
  }

  // Restore purchases: only App Store / Google Play keep purchases to
  // restore; otherwise reloads the wallet.
  Future<void> restore() async {
    if (!usesStoreBilling || !purchasesEnabled) {
      await account.refreshWallet();
      return;
    }
    await (await _iap()).restorePurchases(applicationUserName: account.userId);
    await syncSubscription();
  }

  // VIP auto-renews in the store; when the local expiry passes, ask the
  // server to read the latest renewal from Apple/Google.
  Future<void> syncSubscription() async {
    if (!usesStoreBilling || !purchasesEnabled) {
      return;
    }
    try {
      await Supabase.instance.client.functions
          .invoke('iap-verify', body: {'action': 'sync'});
      await account.refreshWallet();
    } catch (e) {
      _logger.w('subscription sync failed: $e');
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      PurchaseResult result;
      switch (purchase.status) {
        case PurchaseStatus.pending:
          _finish(purchase.productID, PurchaseResult.pending, keep: true);
          continue;
        case PurchaseStatus.canceled:
          result = PurchaseResult.canceled;
          break;
        case PurchaseStatus.error:
          _logger.e('purchase error: ${purchase.error}');
          result = PurchaseResult.failed;
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final verified = await _verify(purchase);
          if (!verified) {
            // leave the transaction open: the store delivers it again on the
            // next launch and the server gets another chance to credit it
            _finish(purchase.productID, PurchaseResult.failed);
            continue;
          }
          result = PurchaseResult.success;
          break;
      }
      if (purchase.pendingCompletePurchase) {
        await (await _iap()).completePurchase(purchase);
      }
      _finish(purchase.productID, result);
    }
  }

  Future<bool> _verify(PurchaseDetails purchase) async {
    final body = Platform.isIOS
        ? {'platform': 'ios', 'transactionId': purchase.purchaseID}
        : {
            'platform': 'android',
            'productId': purchase.productID,
            'purchaseToken': purchase.verificationData.serverVerificationData,
          };
    try {
      await Supabase.instance.client.functions.invoke('iap-verify', body: body);
      await account.refreshWallet();
      return true;
    } catch (e) {
      _logger.e('verify purchase failed: $e');
      return false;
    }
  }

  Future<PurchaseResult> _devBuy(StoreProduct product) async {
    try {
      final transactionId =
          '${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 32)}';
      await Supabase.instance.client.functions.invoke('iap-verify', body: {
        'platform': 'dev',
        'productId': product.id,
        'transactionId': transactionId,
      });
      await account.refreshWallet();
      return PurchaseResult.success;
    } catch (e) {
      _logger.e('dev purchase failed: $e');
      return PurchaseResult.failed;
    }
  }

  void _finish(String productId, PurchaseResult result, {bool keep = false}) {
    final completer = keep ? _waiting[productId] : _waiting.remove(productId);
    if (completer != null && !completer.isCompleted) {
      completer.complete(result);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

// One wait for a T-Kassa order: sleeps between polls and can be woken early.
class _PaymentWait {
  Completer<bool>? _wake;
  bool stopped = false;

  // true when woken to ask T-Bank directly
  Future<bool> sleep(Duration duration) {
    final wake = _wake = Completer<bool>();
    final timer = Timer(duration, () {
      if (!wake.isCompleted) {
        wake.complete(false);
      }
    });
    return wake.future.whenComplete(timer.cancel);
  }

  void wake({bool askBank = false}) {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) {
      wake.complete(askBank);
    }
  }

  void stop() {
    stopped = true;
    wake();
  }
}

final store = _Store();
