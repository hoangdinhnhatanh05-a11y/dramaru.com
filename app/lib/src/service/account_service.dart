import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logger/logger.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/media_language_service.dart';
import 'package:phim_ngan_ai/src/service/playback_settings_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

Logger _logger = Logger();

// Guests can browse and watch free episodes after consenting. One email + OTP
// flow creates or opens a registered account shared with the website. Coins,
// VIP, favorites and saved progress belong only to verified email accounts.
class _Account extends ChangeNotifier with WidgetsBindingObserver {
  static const _walletSyncInterval = Duration(seconds: 30);
  static const _walletSyncTimeout = Duration(seconds: 10);
  final identity = ValueNotifier<String?>(null);
  StreamSubscription<AuthState>? _authChanges;
  int _walletRequest = 0;
  int? _walletInFlight;
  Timer? _walletTimer;
  bool _walletSyncStarted = false;

  void bindAuth() {
    _authChanges ??= _auth.onAuthStateChange.listen((_) {
      _syncIdentity();
      _updateWalletTimer();
    });
    _syncIdentity();
  }

  void startWalletSync() {
    if (_walletSyncStarted) return;
    _walletSyncStarted = true;
    WidgetsBinding.instance.addObserver(this);
    consent.addListener(_updateWalletTimer);
    _updateWalletTimer();
  }

  void stopWalletSync() {
    if (!_walletSyncStarted) return;
    _walletSyncStarted = false;
    _updateWalletTimer();
    WidgetsBinding.instance.removeObserver(this);
    consent.removeListener(_updateWalletTimer);
  }

  bool get _canSyncWallet =>
      _walletSyncStarted &&
      consent.status == ConsentStatus.given &&
      isRegistered &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void _updateWalletTimer() {
    if (!_canSyncWallet) {
      _walletTimer?.cancel();
      _walletTimer = null;
      return;
    }
    _walletTimer ??=
        Timer.periodic(_walletSyncInterval, (_) => unawaited(_syncWallet()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateWalletTimer();
    if (state == AppLifecycleState.resumed) unawaited(_syncWallet());
  }

  Future<void> _syncWallet() async {
    if (!_canSyncWallet || _walletInFlight != null) return;
    try {
      await _refreshWallet(automatic: true);
    } catch (_) {
      // Keep the last known state. The next foreground check retries.
    }
  }

  void _syncIdentity() {
    final owner = isRegistered ? userId : null;
    unawaited(mediaLanguage.syncForAccount(owner: owner));
    unawaited(playbackSettings.syncForAccount(owner: owner));
    if (identity.value == userId) return;
    _walletRequest++;
    _walletInFlight = null;
    _coins = 0;
    _isVip = false;
    _vipUntil = null;
    _displayName = null;
    identity.value = userId;
    notifyListeners();
  }

  int _coins = 0;
  bool _isVip = false;
  DateTime? _vipUntil;
  String? _displayName;

  GoTrueClient get _auth => Supabase.instance.client.auth;

  int get coins => isRegistered ? _coins : 0;

  bool get isVip => isRegistered && _isVip;

  DateTime? get vipUntil => _vipUntil;

  // VIP was active before but the stored expiry has passed: an auto-renewal
  // may be waiting to be read from the store
  bool get vipLapsed => !_isVip && _vipUntil != null;

  String? get displayName => _displayName;

  String? get userId => _auth.currentUser?.id;

  String? get email => _auth.currentUser?.email;

  bool get isAnonymous => _auth.currentUser?.isAnonymous ?? true;

  bool get isRegistered =>
      !isAnonymous &&
      (_auth.currentUser?.emailConfirmedAt != null) &&
      (email?.isNotEmpty ?? false);

  void requireRegistered() {
    if (!isRegistered) throw StateError('ACCOUNT_REQUIRED');
  }

  bool get isLogin => userId != null;

  // Signs in anonymously when there is no account yet: only once the viewer
  // has consented to the processing of personal data.
  Future<void> init() async {
    bindAuth();
    try {
      if (_auth.currentSession == null) {
        await _newGuest();
      }
      await refreshWallet();
    } catch (e) {
      // offline on first launch: the pages show their own retry state
      _logger.e('sign in failed: $e');
    }
  }

  Future<void> refreshWallet() => _refreshWallet();

  Future<void> _refreshWallet({bool automatic = false}) async {
    // OTP verification updates the session before the auth stream is delivered.
    // Sync identity first so that late event cannot discard this wallet result.
    _syncIdentity();
    if (!isRegistered) {
      _coins = 0;
      _isVip = false;
      _vipUntil = null;
      return;
    }
    final owner = userId;
    final request = ++_walletRequest;
    _walletInFlight = request;
    try {
      final response = Request.rpc(GET_MY_WALLET);
      final wallet = automatic
          ? await response.timeout(_walletSyncTimeout)
          : await response;
      if (owner != userId || request != _walletRequest) return;
      if (wallet is Map<String, dynamic>) {
        final coins = wallet['coins'] as int? ?? 0;
        final isVip = wallet['is_vip'] as bool? ?? false;
        final vipUntil = wallet['vip_until'] == null
            ? null
            : DateTime.parse(wallet['vip_until'] as String).toLocal();
        final displayName = wallet['display_name'] as String?;
        if (automatic &&
            coins == _coins &&
            isVip == _isVip &&
            vipUntil == _vipUntil &&
            displayName == _displayName) return;
        _coins = coins;
        _isVip = isVip;
        _vipUntil = vipUntil;
        _displayName = displayName;
        notifyListeners();
      }
    } finally {
      if (_walletInFlight == request) _walletInFlight = null;
    }
  }

  void setCoins(int coins) {
    _coins = coins;
    notifyListeners();
  }

  // One email flow signs in existing accounts or creates a verified account.
  Future<void> sendLoginCode(String email) async {
    await _auth.signInWithOtp(
        email: email.trim().toLowerCase(), shouldCreateUser: true);
  }

  Future<void> verifyLoginCode(String email, String code) async {
    await _auth.verifyOTP(type: OtpType.email, email: email, token: code);
    await refreshWallet();
    await consent.onAccountChanged();
  }

  // Email + password, only for accounts that have a password (the App Store
  // review demo account); everyone else signs in with a code.
  Future<void> signInWithPassword(String email, String password) async {
    await _auth.signInWithPassword(email: email, password: password);
    await refreshWallet();
    await consent.onAccountChanged();
  }

  // A new guest session. When this device has already consented (signed
  // out or the old session was lost) the consent is recorded for
  // the new account at once; on the consent screen accept() records it.
  // When signing in fails here (offline), the next init() makes the guest.
  Future<void> _newGuest() async {
    await _auth.signInAnonymously();
    await consent.onAccountChanged(newGuest: true);
  }

  // Account deletion is a request: an operator carries it out within 30 days
  // and keeps payment records. Until then the viewer may cancel it.
  // Returns the deadline of the pending request, or null when there is none.
  Future<DateTime?> deletionDueAt() async {
    if (!isRegistered) return null;
    return _deletionDue(await Request.rpc('get_my_account_deletion'));
  }

  Future<DateTime> requestDeletion() async {
    requireRegistered();
    final source = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      _ => 'app',
    };
    final due = _deletionDue(
        await Request.rpc('request_account_deletion', {'p_source': source}));
    if (due == null) throw StateError('ACCOUNT_DELETION_NOT_RECORDED');
    return due;
  }

  Future<void> cancelDeletion() async {
    requireRegistered();
    await Request.rpc('cancel_account_deletion');
  }

  DateTime? _deletionDue(dynamic request) {
    if (request is! Map || request['status'] != 'pending') return null;
    final due = request['due_at'];
    return due is String ? DateTime.parse(due).toLocal() : null;
  }

  // Back to a fresh anonymous account.
  Future<void> signOut() async {
    await _auth.signOut();
    await _newGuest();
    await refreshWallet();
  }
}

final account = _Account();
