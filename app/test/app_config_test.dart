import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/app_config_service.dart';
import 'package:phim_ngan_ai/src/widgets/app_config_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(appLocale);
  const channel = MethodChannel('dramaru/app_info');
  final calls = <Map<String, dynamic>>[];
  late Object? answer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    answer = {'update': 'none', 'maintenance': false};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => 8);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  AppConfigService service() => AppConfigService(fetch: (params) async {
        calls.add(params);
        final value = answer;
        if (value is Exception) throw value;
        return value;
      });

  Future<AppConfigService> pumpGate(WidgetTester tester) async {
    final s = service();
    await s.refresh(force: true);
    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (_, child) => AppConfigGate(service: s, child: child!),
      home: const Scaffold(body: Text('app content')),
    ));
    await tester.pumpAndSettle();
    return s;
  }

  test('sends only the platform and build, and fails open', () async {
    final s = service();
    await s.refresh(force: true);
    expect(calls.single, {'p_platform': 'android', 'p_build': 8});
    expect(s.value.update, AppUpdate.none);

    // throttled until minInterval passes, unless forced
    await s.refresh();
    expect(calls, hasLength(1));
    answer = {'update': 'required', 'store_url': 'https://store.example'};
    await s.refresh(force: true);
    expect(s.value.update, AppUpdate.required);

    // an error keeps the last answer instead of unblocking or blocking
    answer = Exception('offline');
    await s.refresh(force: true);
    expect(s.value.update, AppUpdate.required);

    final fresh = service();
    await fresh.refresh(force: true);
    expect(fresh.value.update, AppUpdate.none);
    expect(fresh.value.maintenance, isFalse);
  });

  test('a missing native build number is sent as null', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await service().refresh(force: true);
    expect(calls.single['p_build'], isNull);
  });

  testWidgets('nothing changes when the server allows this build',
      (tester) async {
    await pumpGate(tester);
    expect(find.text('app content'), findsOneWidget);
    expect(find.byKey(const Key('update-banner')), findsNothing);
  });

  testWidgets('maintenance replaces the app and retries on demand',
      (tester) async {
    answer = {'update': 'none', 'maintenance': true, 'message': null};
    await pumpGate(tester);
    expect(find.byKey(const Key('maintenance-page')), findsOneWidget);
    expect(find.text(l10n.maintenanceBody), findsOneWidget);
    expect(find.text('app content'), findsNothing);

    answer = {'update': 'none', 'maintenance': false};
    await tester.tap(find.text(l10n.retry));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect(find.byKey(const Key('maintenance-page')), findsNothing);
    expect(find.text('app content'), findsOneWidget);
  });

  testWidgets('maintenance shows the operator message', (tester) async {
    answer = {'maintenance': true, 'message': 'Вернёмся в 03:00 МСК'};
    await pumpGate(tester);
    expect(find.text('Вернёмся в 03:00 МСК'), findsOneWidget);
  });

  testWidgets('a required update blocks the app with an update button',
      (tester) async {
    answer = {'update': 'required', 'store_url': 'https://store.example'};
    await pumpGate(tester);
    expect(find.byKey(const Key('update-required-page')), findsOneWidget);
    expect(find.text(l10n.updateRequiredTitle), findsOneWidget);
    expect(find.widgetWithText(FilledButton, l10n.updateAction),
        findsOneWidget);
    expect(find.text('app content'), findsNothing);
  });

  testWidgets('an offered update is a banner that stays closed per build',
      (tester) async {
    answer = {
      'update': 'recommended',
      'latest_build': 12,
      'store_url': 'https://store.example',
    };
    final s = await pumpGate(tester);
    expect(find.text('app content'), findsOneWidget);
    expect(find.byKey(const Key('update-banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('update-banner-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-banner')), findsNothing);
    expect(await s.isDismissed(12), isTrue);
    expect(await s.isDismissed(13), isFalse);

    // a later build is offered again
    answer = {
      'update': 'recommended',
      'latest_build': 13,
      'store_url': 'https://store.example',
    };
    await s.refresh(force: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-banner')), findsOneWidget);
  });

  testWidgets('no store link means no banner', (tester) async {
    answer = {'update': 'recommended', 'latest_build': 12};
    await pumpGate(tester);
    expect(find.byKey(const Key('update-banner')), findsNothing);
  });
}
