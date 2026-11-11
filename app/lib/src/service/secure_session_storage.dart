import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

// Session tokens (JWT + refresh token) belong in the platform keystore/keychain,
// not in plaintext SharedPreferences — security review R2-1 / OWASP MASVS-STORE-1.
// supabase_flutter's default storage is SharedPreferencesLocalStorage; this class
// replaces it through Supabase.initialize(authOptions: ...).
class SecureSessionLocalStorage extends LocalStorage {
  SecureSessionLocalStorage(
      {String endpoint = supabaseUrl,
      FlutterSecureStorage storage = const FlutterSecureStorage(),
      this.retryDelay = const Duration(milliseconds: 300)})
      : _key = 'supabase_session:${Uri.parse(endpoint).origin}',
        _storage = storage;
  final String _key;
  static const _legacyKey = 'supabase_session';

  final FlutterSecureStorage _storage;
  final Duration retryDelay;
  final _logger = Logger();

  // The Keychain / Keystore may refuse a read (iOS -25308 before the first
  // unlock, -34018 without the entitlement, a restored device). Startup must
  // not hang on a white screen: after a few tries this run continues signed
  // out, and nothing is written or removed, so the stored account comes back
  // on the next launch instead of being replaced by a new guest.
  bool _unavailable = false;
  bool get unavailable => _unavailable;

  Future<String?> _read(String key) async {
    for (var attempt = 1;; attempt++) {
      try {
        return await _storage.read(key: key);
      } catch (e) {
        if (attempt >= 3) {
          _unavailable = true;
          _logger.w('secure session storage unavailable: $e');
          return null;
        }
        await Future<void>.delayed(retryDelay);
      }
    }
  }

  Future<void> _write(String key, String value) async {
    if (_unavailable) return;
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      _logger.w('secure session not saved: $e');
    }
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() async {
    final current = await _read(_key);
    if (current != null || _unavailable) return current;
    if (await _read('$_key:migrated') == 'true' || _unavailable) return null;
    final legacy = await _read(_legacyKey);
    if (_unavailable) return null;
    // Preserve the old entry so switching back to the local backend remains recoverable.
    if (legacy != null) await _write(_key, legacy);
    await _write('$_key:migrated', 'true');
    return legacy;
  }

  @override
  Future<void> removePersistedSession() async {
    if (_unavailable) return;
    await _write('$_key:migrated', 'true');
    try {
      await _storage.delete(key: _key);
    } catch (e) {
      _logger.w('secure session not removed: $e');
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) =>
      _write(_key, persistSessionString);
}

// Reject a restored token only when this backend explicitly rejects it. Offline
// startup keeps the session, so a connection failure never creates a new guest.
Future<void> validateRestoredSession(GoTrueClient auth) async {
  if (auth.currentSession == null) return;
  try {
    await auth.getUser().timeout(const Duration(seconds: 8));
  } on AuthException catch (error) {
    if (['401', '403', '404'].contains(error.statusCode)) {
      // An expired access token may still have a valid refresh token.
      try {
        await auth.refreshSession().timeout(const Duration(seconds: 8));
      } on AuthException catch (refreshError) {
        if (['400', '401', '403', '404'].contains(refreshError.statusCode)) {
          await auth.signOut(scope: SignOutScope.local).catchError((_) {});
        }
      } catch (_) {/* retain the cached session on network failure */}
    }
  } catch (_) {/* retry on the next launch; do not erase offline access */}
}

// One-time move of a session saved by the old plaintext storage into the secure
// storage, so updating the app does not sign anybody out.
// The key is the one supabase_flutter used by default: "sb-<first host label>-auth-token".
// It is removed afterwards, so this runs at most once per install.
Future<void> migrateLegacySession(GoTrueClient auth) async {
  final logger = Logger();
  try {
    if (auth.currentSession != null) return;
    final prefs = await SharedPreferences.getInstance();
    final legacyKey =
        'sb-${Uri.parse(supabaseUrl).host.split('.').first}-auth-token';
    final legacy = prefs.getString(legacyKey);
    if (legacy == null || legacy.isEmpty) return;
    // supabase_flutter restores persisted sessions the same way; the auth state
    // listener then writes the session into the new secure storage on its own.
    await auth.setInitialSession(legacy);
    await prefs.remove(legacyKey);
    logger.i('legacy session moved to secure storage');
  } catch (e) {
    // a broken legacy session only means signing in again
    logger.w('legacy session migration skipped: $e');
  }
}
