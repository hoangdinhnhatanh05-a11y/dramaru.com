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
  SecureSessionLocalStorage({String endpoint = supabaseUrl})
      : _key = 'supabase_session:${Uri.parse(endpoint).origin}';
  final String _key;
  static const _legacyKey = 'supabase_session';

  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() async {
    final current = await _storage.read(key: _key);
    if (current != null) return current;
    if (await _storage.read(key: '$_key:migrated') == 'true') return null;
    final legacy = await _storage.read(key: _legacyKey);
    // Preserve the old entry so switching back to the local backend remains recoverable.
    if (legacy != null) await _storage.write(key: _key, value: legacy);
    await _storage.write(key: '$_key:migrated', value: 'true');
    return legacy;
  }

  @override
  Future<void> removePersistedSession() async {
    await _storage.write(key: '$_key:migrated', value: 'true');
    await _storage.delete(key: _key);
  }

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);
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
// storage, so updating the app does not sign anybody out (guests keep their coins).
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
