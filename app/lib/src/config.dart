import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';

// Build-time settings, passed with:
//   flutter run --dart-define-from-file=env/local.json
// The publishable (anon) key is meant to ship inside the app; access control
// lives in the database (RLS + functions), never in the client.
const supabaseUrl = String.fromEnvironment('SUPABASE_URL',
    defaultValue: 'http://127.0.0.1:54321');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

// How coins and VIP passes are sold (PAYMENT_PROVIDER):
//   tkassa - rubles through T-Bank internet acquiring: the tkassa-init Edge
//            Function returns a payment page, the server credits the account
//            when T-Bank confirms (default; Android and later the website)
//   iap    - App Store / Google Play In-App Purchase + iap-verify (kept for
//            markets where store billing works)
//   dev    - local testing only: purchases go straight to iap-verify, which
//            accepts them only when it runs with IAP_ALLOW_UNVERIFIED=true
enum PaymentProvider { tkassa, iap, dev }

const _paymentProviderName =
    String.fromEnvironment('PAYMENT_PROVIDER', defaultValue: 'tkassa');

final PaymentProvider paymentProvider = PaymentProvider.values
    .firstWhere((p) => p.name == _paymentProviderName, orElse: () {
  assert(false, 'unknown PAYMENT_PROVIDER "$_paymentProviderName"');
  return PaymentProvider.tkassa;
});

// iOS ships as a "reader" app (App Store guideline 3.1.3(a)): no coins and
// no commerce at all. VIP passes are sold on the website and reach the app
// through the same email login.
const iosReaderMode =
    bool.fromEnvironment('IOS_READER_MODE', defaultValue: true);

// Optional page shown as "Управление аккаунтом" in reader mode. Empty = no
// link. Keep it EMPTY in App Store builds: a reader app may link to an
// outside account page only with Apple's External Link Account Entitlement,
// which also requires the com.apple.developer.storekit.external-link.account
// entitlement, the SKExternalLinkAccount key in Info.plist and opening the
// link through StoreKit's ExternalLinkAccount API (system disclosure sheet).
// None of that is in ios/Runner yet: this flag only opens the URL directly,
// which App Review rejects (3.1.1 / 3.1.3).
const iosAccountLinkUrl = String.fromEnvironment('IOS_ACCOUNT_LINK_URL');

// Integration tests may force reader mode on or off.
@visibleForTesting
bool? debugReaderModeOverride;

// The single switch for everything commerce-related: coin balance, check-in,
// store, prices and unlocking with coins are hidden while it is true.
bool get readerMode =>
    debugReaderModeOverride ?? (Platform.isIOS && iosReaderMode);

// The website (another project in this repo) serves the legal documents
// and /legal-versions.json. Pages for apps live under /doc/: no site
// navigation around them. Everything the app opens or loads stays on our own
// hosts in Russia (152-FZ art. 12: no cross-border transfer).
const siteUrl =
    String.fromEnvironment('SITE_URL', defaultValue: 'https://dramaru.example');

// TERMS_URL / PRIVACY_URL override the pages derived from SITE_URL.
const _termsUrlOverride = String.fromEnvironment('TERMS_URL');
const _privacyUrlOverride = String.fromEnvironment('PRIVACY_URL');

const termsUrl = _termsUrlOverride == ''
    ? '$siteUrl/doc/terms/'
    : _termsUrlOverride;
const privacyUrl = _privacyUrlOverride == ''
    ? '$siteUrl/doc/privacy/'
    : _privacyUrlOverride;
// consent to personal data processing (152-FZ art. 9)
const consentUrl = '$siteUrl/doc/consent/';
const supportUrl = '$siteUrl/doc/support/';
// versions of the documents above, read when a consent is recorded
const legalVersionsUrl = '$siteUrl/legal-versions.json';
// "Написать в поддержку": this address when set, otherwise the support page
const supportEmail = String.fromEnvironment('SUPPORT_EMAIL');
