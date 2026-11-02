import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/start_gate.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Widget gate(String userId, Future<Map<String, dynamic>> Function() load) =>
      MaterialApp(
          locale: appLocale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GenreGate(
              userId: userId,
              loadPreferences: load,
              child: const Text('home', key: Key('test-home'))));

  testWidgets('cached account enters immediately without calling the RPC',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reco.onboarded.viewer': true});
    var calls = 0;
    await tester.pumpWidget(gate('viewer', () async {
      calls++;
      throw StateError('must not call');
    }));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('test-home')), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('server onboarded flag is cached and skips RPC on next mount',
      (tester) async {
    var calls = 0;
    Future<Map<String, dynamic>> load() async {
      calls++;
      return {'onboarded': true, 'enabled': true};
    }

    await tester.pumpWidget(gate('viewer', load));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('test-home')), findsOneWidget);
    expect(
        (await SharedPreferences.getInstance())
            .getBool('reco.onboarded.viewer'),
        isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(gate('viewer', load));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('a different account cannot reuse a cached onboarding flag',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reco.onboarded.first': true});
    var calls = 0;
    await tester.pumpWidget(gate('second', () async {
      calls++;
      return {'onboarded': true, 'enabled': true};
    }));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(
        (await SharedPreferences.getInstance())
            .getBool('reco.onboarded.second'),
        isTrue);
  });

  testWidgets(
      'slow RPC stops blocking after three seconds without caching a failure',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(gate('viewer', () => pending.future));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2999));
    expect(find.byKey(const Key('test-home')), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const Key('test-home')), findsOneWidget);
    pending.complete({'onboarded': true, 'enabled': true});
    await tester.pumpAndSettle();
    expect(
        (await SharedPreferences.getInstance())
            .getBool('reco.onboarded.viewer'),
        isNull);
  });

  testWidgets('network failure enters the app and retries on another launch',
      (tester) async {
    var calls = 0;
    Future<Map<String, dynamic>> load() async {
      calls++;
      throw StateError('offline');
    }

    await tester.pumpWidget(gate('viewer', load));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('test-home')), findsOneWidget);
    expect(
        (await SharedPreferences.getInstance())
            .getBool('reco.onboarded.viewer'),
        isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(gate('viewer', load));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets(
      'late result from a previous account cannot set the new account cache',
      (tester) async {
    final old = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(gate('first', () => old.future));
    await tester.pump();
    await tester.pumpWidget(
        gate('second', () async => {'onboarded': false, 'enabled': false}));
    await tester.pumpAndSettle();
    old.complete({'onboarded': true, 'enabled': true});
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('reco.onboarded.first'), isNull);
    expect(prefs.getBool('reco.onboarded.second'), isNull);
    expect(find.byKey(const Key('test-home')), findsOneWidget);
  });
}
