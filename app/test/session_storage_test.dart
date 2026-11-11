import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:phim_ngan_ai/src/service/secure_session_storage.dart';

class SessionProbe extends GoTrueClient {
  SessionProbe() : super(autoRefreshToken: false);
  bool signedOut = false, refreshed = false;
  Object? getFailure = const AuthException('expired', statusCode: '401');
  Object? refreshFailure;
  final viewer = User(
      id: 'viewer',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '2026-11-01T00:00:00Z');
  @override
  Session? get currentSession => signedOut
      ? null
      : Session(
          accessToken: 'fixture',
          tokenType: 'bearer',
          user: viewer,
          refreshToken: 'fixture-refresh');
  @override
  Future<UserResponse> getUser([String? jwt]) async {
    if (getFailure != null) throw getFailure!;
    return UserResponse.fromJson(viewer.toJson());
  }

  @override
  Future<AuthResponse> refreshSession([String? token]) async {
    refreshed = true;
    if (refreshFailure != null) throw refreshFailure!;
    return AuthResponse(session: currentSession, user: viewer);
  }

  @override
  Future<void> signOut({SignOutScope scope = SignOutScope.local}) async {
    signedOut = true;
  }
}

// Keychain / Keystore that refuses reads [failures] times, then works.
class FlakyStorage extends FlutterSecureStorage {
  FlakyStorage(this.failures);
  int failures;
  final values = <String, String>{};
  final writes = <String>[];
  int reads = 0;

  @override
  Future<String?> read(
      {required String key,
      AppleOptions? iOptions,
      AndroidOptions? aOptions,
      LinuxOptions? lOptions,
      WebOptions? webOptions,
      AppleOptions? mOptions,
      WindowsOptions? wOptions}) async {
    reads++;
    if (failures > 0) {
      failures--;
      throw PlatformException(
          code: '-25308', message: 'Interaction not allowed');
    }
    return values[key];
  }

  @override
  Future<void> write(
      {required String key,
      required String? value,
      AppleOptions? iOptions,
      AndroidOptions? aOptions,
      LinuxOptions? lOptions,
      WebOptions? webOptions,
      AppleOptions? mOptions,
      WindowsOptions? wOptions}) async {
    writes.add(key);
    if (value != null) values[key] = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('expired tokens refresh without signing out a valid account', () async {
    final auth = SessionProbe();
    await validateRestoredSession(auth);
    expect(auth.refreshed, true);
    expect(auth.signedOut, false);
    auth.dispose();
  });
  test(
      'network failure preserves the session; a foreign refresh token clears it',
      () async {
    final offline = SessionProbe()..getFailure = TimeoutException('offline');
    await validateRestoredSession(offline);
    expect(offline.signedOut, false);
    offline.dispose();
    final foreign = SessionProbe()
      ..refreshFailure =
          const AuthException('invalid refresh', statusCode: '400');
    await validateRestoredSession(foreign);
    expect(foreign.signedOut, true);
    foreign.dispose();
  });
  test(
      'server sessions are isolated from the local backend and survive switching back',
      () async {
    final local =
        SecureSessionLocalStorage(endpoint: 'http://192.168.1.43:54321');
    final server = SecureSessionLocalStorage(endpoint: 'https://45.81.33.78');
    await local.persistSession('local-session');
    await server.persistSession('server-session');
    expect(await local.accessToken(), 'local-session');
    expect(await server.accessToken(), 'server-session');
    await server.removePersistedSession();
    expect(await server.accessToken(), isNull);
    expect(await local.accessToken(), 'local-session');
  });
  test(
      'legacy migration preserves credentials but logout never restores them again',
      () async {
    FlutterSecureStorage.setMockInitialValues(
        {'supabase_session': 'legacy-session'});
    final server = SecureSessionLocalStorage(endpoint: 'https://45.81.33.78');
    expect(await server.hasAccessToken(), true);
    expect(await server.accessToken(), 'legacy-session');
    await server.removePersistedSession();
    expect(await server.accessToken(), isNull);
    final old =
        SecureSessionLocalStorage(endpoint: 'http://192.168.1.43:54321');
    expect(await old.accessToken(), 'legacy-session');
  });
  test('a refusing keychain neither hangs startup nor replaces the account',
      () async {
    final keychain = FlakyStorage(100)
      ..values['supabase_session:https://45.81.33.78'] = 'saved-account';
    final storage = SecureSessionLocalStorage(
        endpoint: 'https://45.81.33.78',
        storage: keychain,
        retryDelay: Duration.zero);
    expect(await storage.accessToken(), isNull);
    expect(storage.unavailable, isTrue);
    expect(keychain.reads, 3);
    // a guest created during this run is not saved over the account
    await storage.persistSession('new-guest');
    await storage.removePersistedSession();
    expect(keychain.writes, isEmpty);
    expect(keychain.values['supabase_session:https://45.81.33.78'],
        'saved-account');
  });
  test('a keychain that recovers on retry restores the account', () async {
    final keychain = FlakyStorage(2)
      ..values['supabase_session:https://45.81.33.78'] = 'saved-account';
    final storage = SecureSessionLocalStorage(
        endpoint: 'https://45.81.33.78',
        storage: keychain,
        retryDelay: Duration.zero);
    expect(await storage.accessToken(), 'saved-account');
    expect(storage.unavailable, isFalse);
  });
}
