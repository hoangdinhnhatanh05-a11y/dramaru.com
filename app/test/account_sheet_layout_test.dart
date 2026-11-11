import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// APP-11: on an iPhone SE (375×667) with large text and the keyboard up the
// form is taller than the space left; it scrolls and every button stays
// reachable instead of overflowing under the keyboard.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const toast = MethodChannel('PonnamKarthik/fluttertoast');
  final codesSent = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(toast, (_) async => true);
    await Supabase.initialize(
      url: 'https://layout.example.test',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        authFlowType: AuthFlowType.implicit,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        if (request.url.path != '/auth/v1/otp') {
          throw StateError('Unexpected request: ${request.url.path}');
        }
        codesSent.add(jsonDecode(request.body)['email'] as String);
        return http.Response('{}', 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(toast, null);
  });

  testWidgets('small phone, large text, keyboard up: the form scrolls',
      (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    // keyboard with the suggestion bar on an iPhone SE
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(MaterialApp(
      locale: appLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAccountSheet(context, AccountSheetMode.login),
            child: const Text('Open login'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open login'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no overflow');

    await tester.enterText(
        find.byKey(const Key('account-email')), 'viewer@example.test');
    await tester.ensureVisible(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    expect(codesSent, ['viewer@example.test']);

    // the code step is taller still: confirm, resend and change address
    expect(find.byKey(const Key('account-code')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'no overflow');
    for (final key in ['account-submit', 'account-resend']) {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      final box = tester.getRect(find.byKey(Key(key)));
      // above the keyboard
      expect(box.bottom, lessThanOrEqualTo(667 - 260), reason: key);
    }
    expect(find.byKey(const Key('account-submit')).hitTestable(),
        findsOneWidget);
  });
}
