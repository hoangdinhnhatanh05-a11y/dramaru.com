import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/reader_account_link_service.dart';
import 'package:phim_ngan_ai/src/widgets/reader_account_link.dart';
import 'package:phim_ngan_ai/src/theme.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('reader-account-link-test');
  const url = 'https://drama.example.test/account/';
  final calls = <MethodCall>[];
  final services = <ReaderAccountLinkService>[];
  String? nativeUrl;
  bool enabled = true;
  Completer<bool>? opening;
  PlatformException? failure;
  bool openResult = true;

  ReaderAccountLinkService service({String expected = url}) {
    final s = ReaderAccountLinkService(
        channel: channel, expectedUrl: expected, enabled: () => enabled);
    services.add(s);
    return s;
  }

  setUp(() {
    nativeUrl = url;
    enabled = true;
    opening = null;
    failure = null;
    openResult = true;
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      if (failure != null) throw failure!;
      if (call.method == 'availableUrl') return nativeUrl;
      if (call.method == 'open') return opening?.future ?? openResult;
      throw MissingPluginException();
    });
  });
  tearDown(() {
    for (final s in services) {
      s.dispose();
    }
    services.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('disabled, unset and invalid URLs never query StoreKit', () async {
    enabled = false;
    await service().refresh();
    enabled = true;
    for (final input in [
      '',
      'http://drama.example.test/account/',
      'https://drama.example.test/account/?email=private',
      'https://user:password@drama.example.test/account/',
      'https://localhost/account/'
    ]) {
      final s = service(expected: input);
      await s.refresh();
      expect(s.url, isNull);
    }
    expect(calls, isEmpty);
  });

  test('native eligibility and the same static plist URL are required',
      () async {
    final s = service();
    nativeUrl = null;
    await s.refresh();
    expect(s.url, isNull);
    nativeUrl = 'https://other.example.test/account/';
    await s.refresh();
    expect(s.url, isNull);
    nativeUrl = url;
    await s.refresh();
    expect(s.url.toString(), url);
    nativeUrl = null;
    await s.refresh();
    expect(await s.open(), ReaderAccountLinkResult.unavailable);
    expect(calls.where((c) => c.method == 'open'), isEmpty);
  });

  test('one native open at a time, with the exact configured URL', () async {
    final s = service();
    await s.refresh();
    opening = Completer<bool>();
    final first = s.open();
    await Future<void>.delayed(Duration.zero);
    expect(s.opening, isTrue);
    expect(await s.open(), ReaderAccountLinkResult.unavailable);
    expect(calls.where((c) => c.method == 'open').single.arguments, url);
    opening!.complete(true);
    expect(await first, ReaderAccountLinkResult.opened);
    expect(s.opening, isFalse);
  });

  test('cancellation does not become an error or launch a fallback browser',
      () async {
    openResult = false;
    final s = service();
    await s.refresh();
    expect(await s.open(), ReaderAccountLinkResult.canceled);
    expect(calls.map((c) => c.method), ['availableUrl', 'open']);
  });

  test('missing native permission/plugin stays hidden', () async {
    failure = PlatformException(code: 'UNAVAILABLE');
    final s = service();
    await s.refresh();
    expect(s.url, isNull);
    expect(await s.open(), ReaderAccountLinkResult.unavailable);
  });

  Future<void> show(WidgetTester tester, ReaderAccountLinkService s,
      Future<void> Function() returned) async {
    await tester.pumpWidget(MaterialApp(
        locale: appLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: appTheme,
        home: Scaffold(
            body: ReaderAccountLink(service: s, onReturned: returned))));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'profile link contains the domain, is underlined and refreshes access after returning',
      (tester) async {
    var refreshed = 0;
    await show(tester, service(), () async {
      refreshed++;
    });
    final label = lookupAppLocalizations(appLocale)
        .accountManageOnWebsite('drama.example.test');
    final text = tester.widget<Text>(find.text(label));
    expect(text.style!.decoration, TextDecoration.underline);
    expect(find.byKey(const Key('reader-account-link')), findsOneWidget);
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    expect(calls.where((c) => c.method == 'open').length, 1);
  });

  testWidgets('profile shows no outbound link without StoreKit eligibility',
      (tester) async {
    nativeUrl = null;
    await show(tester, service(), () async {});
    expect(find.byKey(const Key('reader-account-link')), findsNothing);
  });
}
