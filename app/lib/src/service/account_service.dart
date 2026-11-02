import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

Logger _logger = Logger();

// The viewer's account and coin wallet. Every install starts as an anonymous
// Supabase user (created only after the consent screen, see
// consent_service.dart), so viewers can watch and unlock without a sign-up
// form. The
// account is "saved" by attaching an email (6-digit code), which keeps coins
// and VIP when the viewer changes phone. The same email signs in on the
// website, where VIP passes are sold for the iOS reader app.
class _Account extends ChangeNotifier {
  final identity = ValueNotifier<String?>(null);
  StreamSubscription<AuthState>? _authChanges;
  int _walletRequest = 0;

  void bindAuth() {
    _authChanges ??= _auth.onAuthStateChange.listen((_) => _syncIdentity());
    _syncIdentity();
  }

  void _syncIdentity() {
    if (identity.value == userId) return;
    _walletRequest++;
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

  int get coins => _coins;

  bool get isVip => _isVip;

  DateTime? get vipUntil => _vipUntil;

  // VIP was active before but the stored expiry has passed: an auto-renewal
  // may be waiting to be read from the store
  bool get vipLapsed => !_isVip && _vipUntil != null;

  String? get displayName => _displayName;

  String? get userId => _auth.currentUser?.id;

  String? get email => _auth.currentUser?.email;

  bool get isAnonymous => _auth.currentUser?.isAnonymous ?? true;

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

  Future<void> refreshWallet() async {
    final owner = userId;
    final request = ++_walletRequest;
    final wallet = await Request.rpc(GET_MY_WALLET);
    if (owner != userId || request != _walletRequest) return;
    if (wallet is Map<String, dynamic>) {
      _coins = wallet['coins'] as int? ?? 0;
      _isVip = wallet['is_vip'] as bool? ?? false;
      _vipUntil = wallet['vip_until'] == null
          ? null
          : DateTime.parse(wallet['vip_until'] as String).toLocal();
      _displayName = wallet['display_name'] as String?;
      notifyListeners();
    }
  }

  void setCoins(int coins) {
    _coins = coins;
    notifyListeners();
  }

  // Step 1 of saving an anonymous account: sends a code to the email.
  // Returns false when the project does not ask for a code (email
  // confirmation turned off) and the email is already attached.
  // Throws AuthException with code 'email_exists' when the email already
  // belongs to another account; use sendLoginCode() for that one.
  Future<bool> sendLinkCode(String email) async {
    final res = await _auth.updateUser(UserAttributes(email: email));
    if (res.user?.email == email) {
      await refreshWallet();
      return false;
    }
    return true;
  }

  Future<void> verifyLinkCode(String email, String code) async {
    await _auth.verifyOTP(type: OtpType.emailChange, email: email, token: code);
    await refreshWallet();
  }

  // Sign in to an existing account on this phone (coins of the current
  // anonymous account stay behind).
  Future<void> sendLoginCode(String email) async {
    await _auth.signInWithOtp(email: email, shouldCreateUser: false);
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

  // A new anonymous account. When this device has already consented (signed
  // out, deleted, or the old session was lost) the consent is recorded for
  // the new account at once; on the consent screen accept() records it.
  // When signing in fails here (offline), the next init() makes the guest.
  Future<void> _newGuest() async {
    await _auth.signInAnonymously();
    await consent.onAccountChanged(newGuest: true);
  }

  // Back to a fresh anonymous account.
  Future<void> signOut() async {
    await _auth.signOut();
    await _newGuest();
    await refreshWallet();
  }

  // Deletes the account and all its data on the server (App Store rule 5.1.1)
  // and continues as a new guest; without [newGuest] (consent withdrawn) no
  // account is left on this device.
  Future<void> deleteAccount({bool newGuest = true}) async {
    await Request.rpc('delete_my_account');
    await _auth.signOut(scope: SignOutScope.local);
    if (!newGuest) {
      _coins = 0;
      _isVip = false;
      _vipUntil = null;
      _displayName = null;
      notifyListeners();
      return;
    }
    await _newGuest();
    await refreshWallet();
  }
}

final account = _Account();
