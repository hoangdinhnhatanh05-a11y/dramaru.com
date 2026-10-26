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
  static const _key = 'supabase_session';

  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);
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
