import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/common.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/feed_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> feedRow(String id) => {
      'drama_meta': {'drama_id': id, 'drama_title': 'Film $id'},
      'video_meta': {'vid': 'episode-$id', 'order': 1, 'vip': false},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Future<List<Map<String, dynamic>>> Function(List<String>, int) fetch;
  final exclusions = <List<String>>[];
  final sizes = <int>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'https://feed.example.test',
        publishableKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage()),
        httpClient: MockClient((request) async {
          expect(request.url.path, '/rest/v1/rpc/get_personal_feed');
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final excluded = (params['p_exclude'] as List).cast<String>();
          final size = params['p_page_size'] as int;
          exclusions.add(excluded);
          sizes.add(size);
          return http.Response(jsonEncode(await fetch(excluded, size)), 200,
              request: request,
              headers: {'content-type': 'application/json'});
        }));
  });
  tearDownAll(() => Supabase.instance.dispose());
  setUp(() {
    exclusions.clear();
    sizes.clear();
  });

  test('one unseen film is followed by the other three lower ranked films',
      () async {
    fetch = (excluded, _) async {
      if (excluded.isEmpty) return [feedRow('new')];
      if (excluded.length == 1) {
        return ['watched', 'skipped', 'finished'].map(feedRow).toList();
      }
      // The API cycles when all eligible titles have been excluded.
      return ['new', 'watched', 'skipped', 'finished'].map(feedRow).toList();
    };
    final service = FeedService();
    expect(await service.loadFeed(), RequestStatus.SUCCESS);
    expect(service.getFeedList().map((row) => row.dramaMeta!.dramaId),
        ['new', 'watched', 'skipped', 'finished']);
    expect(exclusions[1], ['new']);
    expect(service.hasMore, isFalse);
  });

  test('a catalog with only one film stops without repeating or looping',
      () async {
    fetch = (_, __) async => [feedRow('only')];
    final service = FeedService();
    expect(await service.loadFeed(), RequestStatus.SUCCESS);
    expect(service.feedCount, 1);
    expect(service.hasMore, isFalse);
    expect(exclusions.length, 2);
  });

  test('fills one page and preserves ranking without loading the whole catalog',
      () async {
    fetch = (excluded, size) async => List.generate(25, (i) => '$i')
        .where((id) => !excluded.contains(id))
        .take(excluded.isEmpty ? 1 : size)
        .map(feedRow)
        .toList();
    final service = FeedService();
    await service.loadFeed();
    expect(service.feedCount, DEFAULT_FEED_PAGE_SIZE);
    expect(sizes, [10, 9]);
    expect(service.hasMore, isTrue);
    await service.loadFeed();
    expect(service.feedCount, 20);
    expect(service.getFeedList().map((row) => row.dramaMeta!.dramaId).toSet(),
        hasLength(20));
  });

  test('failure after a short page keeps playable films and allows retry',
      () async {
    var offline = true;
    fetch = (excluded, _) async {
      if (excluded.isEmpty) return [feedRow('first')];
      if (offline) throw StateError('offline');
      return excluded.length == 1 ? [feedRow('second')] : [];
    };
    final service = FeedService();
    expect(await service.loadFeed(), RequestStatus.SUCCESS);
    expect(service.feedCount, 1);
    expect(service.hasMore, isTrue);
    offline = false;
    expect(await service.loadFeed(), RequestStatus.SUCCESS);
    expect(service.feedCount, 2);
    expect(service.hasMore, isFalse);
  });

  test('reset discards an old in-flight page and restarts exclusions',
      () async {
    final old = Completer<List<Map<String, dynamic>>>();
    fetch = (_, __) => old.future;
    final service = FeedService();
    final loading = service.loadFeed();
    await Future<void>.delayed(Duration.zero);
    service.dispose();
    old.complete([feedRow('old-account')]);
    expect(await loading, RequestStatus.FAILED);
    expect(service.feedCount, 0);
    fetch = (excluded, _) async => excluded.isEmpty ? [feedRow('fresh')] : [];
    await service.loadFeed();
    expect(exclusions[1], isEmpty);
    expect(service.getFeedList().single.dramaMeta!.dramaId, 'fresh');
  });
}
