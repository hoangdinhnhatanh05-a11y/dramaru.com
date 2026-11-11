import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MemoryAuthStorage extends GotrueAsyncStorage {
  final _values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _values[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    _values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async => _values.remove(key);
}

Map<String, dynamic> drama(String id, int age) =>
    {'drama_id': id, 'drama_title': 'Drama $id', 'age_rating': age};

// The App Store rating is 16+: on iOS (adultContentAvailable false) the app
// never asks the server for 18+ dramas and drops any that still come back
// (saved lists, history). Android keeps the viewer's 18+ choice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const member = '11111111-1111-4111-8111-111111111111';
  final rpcBodies = <String, Map<String, dynamic>>{};

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://adult.example.test',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          pkceAsyncStorage: _MemoryAuthStorage(),
          localStorage: const EmptyLocalStorage()),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        Object? response;
        if (path == '/auth/v1/token') {
          final payload = base64Url.encode(utf8.encode(
              jsonEncode({'sub': member, 'exp': 4102444800})));
          response = {
            'access_token':
                '${base64Url.encode(utf8.encode('{"alg":"HS256"}'))}.$payload.sig',
            'refresh_token': 'refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': member,
              'email': 'viewer@example.test',
              'is_anonymous': false,
              'aud': 'authenticated',
              'created_at': '2026-11-01T00:00:00Z',
              'email_confirmed_at': '2026-11-01T00:00:00Z',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
            },
          };
        } else if (path.startsWith('/rest/v1/rpc/')) {
          final name = path.substring('/rest/v1/rpc/'.length);
          final body = request.body.isEmpty ? null : jsonDecode(request.body);
          rpcBodies[name] =
              body is Map<String, dynamic> ? body : <String, dynamic>{};
          response = switch (name) {
            'get_my_list' || 'search_dramas' => [
                drama('teen', 16),
                drama('adult', 18),
              ],
            'get_continue_watching' => [
                {'drama_meta': drama('teen', 16), 'episode_number': 2},
                {'drama_meta': drama('adult', 18), 'episode_number': 3},
              ],
            _ => throw StateError('Unexpected rpc $name'),
          };
        } else {
          throw StateError('Unexpected request $path');
        }
        return http.Response(jsonEncode(response), 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
    await Supabase.instance.client.auth
        .signInWithPassword(email: 'viewer@example.test', password: 'pw');
  });

  tearDown(() async {
    debugAdultContentOverride = null;
    await ageGate.reset();
    rpcBodies.clear();
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
  });

  Future<void> chooseAdult() async {
    await ageGate.confirm();
    await ageGate.setShowAdult(true);
  }

  test('iOS never requests or lists 18+ dramas, even after opting in',
      () async {
    debugAdultContentOverride = false;
    await chooseAdult();
    expect(ageGate.showAdult, isFalse);
    expect(await ageGate.includeAdult(), isFalse);

    final found = await library.search('drama');
    expect(rpcBodies['search_dramas']!['p_include_adult'], isFalse);
    expect(found.map((d) => d.dramaId), ['teen']);
    expect((await library.myList()).map((d) => d.dramaId), ['teen']);
    expect(
        (await library.continueWatching()).map((e) => e.dramaMeta.dramaId),
        ['teen']);
  });

  test('Android keeps the viewer choice and saved 18+ dramas', () async {
    debugAdultContentOverride = true;
    expect(await ageGate.includeAdult(), isFalse);
    await chooseAdult();
    expect(ageGate.showAdult, isTrue);
    await library.search('drama');
    expect(rpcBodies['search_dramas']!['p_include_adult'], isTrue);
    expect((await library.myList()).map((d) => d.dramaId), ['teen', 'adult']);
    expect(
        (await library.continueWatching()).map((e) => e.dramaMeta.dramaId),
        ['teen', 'adult']);
  });
}
