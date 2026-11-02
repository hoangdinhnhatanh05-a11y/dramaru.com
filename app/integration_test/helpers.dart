import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/search_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';

// The app texts exactly as the app shows them (app_ru.arb): tests find
// widgets by these or by Keys, so wording changes in the ARB file do not
// break them.
final l10n = lookupAppLocalizations(appLocale);

Future<void> pumpUntil(WidgetTester tester, bool Function() condition,
    {String reason = '',
    Duration timeout = const Duration(seconds: 40)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump();
    if (condition()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  fail('timed out waiting for $reason; on screen: ${_screenTexts()}');
}

String _screenTexts() => find
    .byType(RichText)
    .hitTestable()
    .evaluate()
    .map((e) => (e.widget as RichText).text.toPlainText())
    .where((t) => t.trim().isNotEmpty)
    .take(40)
    .join(' | ');

bool visible(Finder finder) => finder.evaluate().isNotEmpty;

bool anyVideoPlaying() => find
    .byType(VideoPlayer)
    .evaluate()
    .any((e) => (e.widget as VideoPlayer).controller.value.isPlaying);

// Taps the first on-screen text containing [text]. Kept-alive tabs hidden
// behind the current one also contain texts, so prefer hit-testable ones;
// otherwise scroll the text to the middle of the screen (away from the
// bottom tab bar) first.
Future<void> tapText(WidgetTester tester, String text) async {
  var onScreen = find.textContaining(text).hitTestable();
  if (onScreen.evaluate().isEmpty) {
    final element = find.textContaining(text).evaluate().first;
    await Scrollable.ensureVisible(element, alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 400));
    onScreen = find.textContaining(text).hitTestable();
  }
  await tester.tap(onScreen.first);
  await tester.pump(const Duration(milliseconds: 300));
}

// Opens a drama through search. The home shelves change with the catalog
// (promoted demo series push the sample dramas off them); search finds a
// drama wherever it ranks. Back from the player leads to the search page:
// closeSearch() returns to the tabs.
Future<void> openDramaBySearch(WidgetTester tester, String query) async {
  await tapTab(tester, l10n.tabHome);
  await openSearch(tester);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.enterText(find.byType(TextField).first, query);
  await pumpUntil(tester, () => visible(find.byType(DramaCoverTile)),
      reason: 'search results for $query');
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byType(DramaCoverTile).first);
}

// The search field of the home header, once it takes taps (switching to the
// home tab animates the page in).
Future<void> openSearch(WidgetTester tester) async {
  final field = find.byKey(const Key('home-search')).hitTestable();
  await pumpUntil(tester, () => visible(field), reason: 'home search field');
  await tester.tap(field);
}

Future<void> closeSearch(WidgetTester tester) async {
  await pumpUntil(tester, () => visible(find.byType(SearchPage)),
      reason: 'search page');
  // the app bar's back arrow (its widget type differs between Flutter versions)
  Navigator.of(tester.element(find.byType(SearchPage))).pop();
  await pumpUntil(tester, () => !visible(find.byType(SearchPage)),
      reason: 'search closed');
}

// Taps a tab of the bottom bar by its label.
Future<void> tapTab(WidgetTester tester, String label) async {
  await tester.tap(find
      .descendant(
          of: find.byType(BottomNavigationBar), matching: find.text(label))
      .first);
  await tester.pump(const Duration(milliseconds: 300));
}

// A fresh install: no Supabase session and no consent remembered on this
// device (both live in SharedPreferences). Call before app.main().
Future<void> clearAppData() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.clear();
}

final consentPage = find.byKey(const Key('consent-page'));

// The consent screen (first launch, or after the consent was withdrawn):
// checks its texts and links and that «Принять и продолжить» stays disabled
// until the required box is ticked, then accepts; [marketing] also ticks the
// optional newsletter box.
Future<void> acceptConsent(WidgetTester tester,
    {bool marketing = false}) async {
  await pumpUntil(tester, () => visible(consentPage), reason: 'consent screen');
  expectRussianOnly('consent screen');
  if (readerMode) {
    expectNoCommerce('consent screen');
  }
  expect(find.text(l10n.appTitle), findsOneWidget);
  expect(find.text(l10n.consentPd), findsOneWidget);
  expect(find.text(l10n.consentMarketing), findsOneWidget);
  // the consent text and the terms name this button and need both links
  expect(find.text(l10n.privacyPolicy), findsOneWidget);
  expect(find.text(l10n.termsOfUse), findsOneWidget);
  expect(find.byKey(const Key('consent-terms')), findsOneWidget);
  expect(find.text(l10n.ageConfirm16), findsOneWidget);
  final continueButton = find.byKey(const Key('consent-continue'));
  expect(
      find.descendant(
          of: continueButton, matching: find.text('Принять и продолжить')),
      findsOneWidget);
  bool canContinue() =>
      tester.widget<FilledButton>(continueButton).onPressed != null;
  Finder checkbox(String key) => find.descendant(
      of: find.byKey(Key(key)), matching: find.byType(Checkbox));
  bool ticked(String key) => tester.widget<Checkbox>(checkbox(key)).value!;
  expect(ticked('consent-pd'), isFalse, reason: 'required box unticked');
  expect(ticked('consent-marketing'), isFalse, reason: 'optional box unticked');
  expect(canContinue(), isFalse, reason: 'continue before any box');
  if (marketing) {
    await tester.tap(checkbox('consent-marketing'));
    await tester.pump();
    expect(ticked('consent-marketing'), isTrue);
    expect(canContinue(), isFalse,
        reason: 'the optional box alone does not allow to continue');
  }
  // the checkbox itself: the label of the required box holds a link
  await tester.tap(checkbox('consent-pd'));
  await tester.pump();
  expect(canContinue(), isTrue, reason: 'continue after the required box');
  await tester.tap(continueButton);
  await pumpUntil(tester, () => !visible(consentPage),
      reason: 'consent accepted');
}

// Waits for the home screen; accepts the consent screen when it shows
// (first launch) and claims the daily check-in when its popup shows (never
// in reader mode, which has no coins).
// the first poster of the home page grid (a tab of get_drama_catalog)
final homePosters = find.byWidgetPredicate((w) =>
    w.key is ValueKey<String> &&
    (w.key as ValueKey<String>).value.startsWith('home-poster-'));

Future<void> waitForHome(WidgetTester tester) async {
  final claim = find.byKey(const Key('checkin-claim'));
  bool homeOrCheckin() =>
      visible(find.byKey(const Key('reco-genres-skip'))) ||
      visible(homePosters) ||
      visible(find.text(l10n.checkinTitle));
  await pumpUntil(tester, () => homeOrCheckin() || visible(consentPage),
      reason: 'home, check-in popup or consent screen');
  if (visible(consentPage)) {
    await acceptConsent(tester);
    await pumpUntil(tester, homeOrCheckin,
        reason: 'home or check-in popup after consent');
  }
  if (visible(find.byKey(const Key('reco-genres-skip')))) {
    await tester.tap(find.byKey(const Key('reco-genres-skip')));
    await pumpUntil(tester, () => visible(homePosters) || visible(find.text(l10n.checkinTitle)),
        reason: 'home after genre onboarding');
  }
  if (visible(find.text(l10n.checkinTitle))) {
    await pumpUntil(
        tester,
        () =>
            visible(claim) &&
            tester.widget<FilledButton>(claim.first).onPressed != null,
        reason: 'check-in status loaded');
    await tester.tap(claim.first);
    await pumpUntil(tester, () => !visible(find.text(l10n.checkinTitle)),
        reason: 'check-in popup closed');
  }
  await pumpUntil(tester, () => visible(homePosters),
      reason: 'home posters');
}

// Opens the profile tab with a guest account: signs out an account left
// signed in by an earlier run, and replaces a guest that still has VIP.
Future<void> openProfileAsGuest(WidgetTester tester) async {
  await tapTab(tester, l10n.tabProfile);
  await pumpUntil(tester, () => visible(find.text(l10n.menuDeleteAccount)),
      reason: 'profile');
  if (!account.isAnonymous) {
    await signOut(tester);
  }
  if (account.isVip) {
    await tapText(tester, l10n.menuDeleteAccount);
    await tapText(tester, l10n.deleteForever);
    await pumpUntil(tester, () => account.isAnonymous && !account.isVip,
        reason: 'new guest');
  }
}

// "Выйти" in the profile, then confirms in the dialog.
Future<void> signOut(WidgetTester tester) async {
  await tapText(tester, l10n.menuSignOut);
  await pumpUntil(tester, () => visible(find.text(l10n.signOutTitle)),
      reason: 'sign out dialog');
  await tester.tap(find.widgetWithText(TextButton, l10n.menuSignOut));
  await pumpUntil(tester, () => account.isAnonymous, reason: 'signed out');
}

// Fills the account sheet with an email, sends the code and enters it from
// Mailpit; the 6th digit submits by itself.
Future<void> signInWithEmailCode(WidgetTester tester, String email) async {
  await clearMailbox();
  final submit = find.byKey(const Key('account-submit'));
  // the sheet slides in from the bottom
  await pumpUntil(tester, () => visible(submit.hitTestable()),
      reason: 'account sheet open');
  await tester.enterText(find.byKey(const Key('account-email')), email);
  expect(
      find.descendant(of: submit, matching: find.text(l10n.accountSendCode)),
      findsOneWidget);
  await tester.tap(submit);
  await pumpUntil(tester, () => visible(find.byKey(const Key('account-code'))),
      reason: 'code field');
  // "Отправить ещё раз через 60 с", counting down, button disabled
  final resend = find.byKey(const Key('account-resend'));
  expect(tester.widget<TextButton>(resend).onPressed, isNull,
      reason: 'resend timer');
  expect(
      List.generate(61, (s) => s)
          .any((s) => visible(find.text(l10n.accountResendIn(s)))),
      isTrue,
      reason: 'resend countdown text');
  await tester.enterText(
      find.byKey(const Key('account-code')), await latestCode(to: email));
}

// ---------------------------------------------------------------- Mailpit

// Local Supabase sends auth emails to Mailpit; read the newest 6-digit code.
const _mailpit = 'http://127.0.0.1:54324/api/v1';

Future<dynamic> _mailpitGet(String path) async {
  final client = HttpClient();
  try {
    final res =
        await (await client.getUrl(Uri.parse('$_mailpit$path'))).close();
    return jsonDecode(await res.transform(utf8.decoder).join());
  } finally {
    client.close();
  }
}

Future<void> clearMailbox() async {
  final client = HttpClient();
  try {
    await (await client.deleteUrl(Uri.parse('$_mailpit/messages'))).close();
  } finally {
    client.close();
  }
}

// [to]: only mail sent to this address
Future<String> latestCode({String? to}) async {
  final path = to == null
      ? '/messages'
      : '/search?query=${Uri.encodeQueryComponent('to:"$to"')}';
  for (var i = 0; i < 40; i++) {
    final list = await _mailpitGet(path);
    final messages = list['messages'] as List;
    if (messages.isNotEmpty) {
      final message = await _mailpitGet('/message/${messages.first['ID']}');
      final match =
          RegExp(r'\b(\d{6})\b').firstMatch(message['Text'] as String);
      if (match != null) {
        return match.group(1)!;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  throw StateError('no code email arrived');
}

// ---------------------------------------------------------------- server setup

// Test setup that only the server may do (demo account, VIP bought on the
// website) uses the LOCAL service-role key. It is read from the running
// stack when the tests are started and never stored in the repo:
//   --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//     | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
// (an iOS app sees no environment variables, so it has to be a define).
String serviceRoleKey() {
  const key = String.fromEnvironment('TEST_SERVICE_ROLE_KEY');
  if (key.isEmpty) {
    fail('TEST_SERVICE_ROLE_KEY is not set: add --dart-define='
        'TEST_SERVICE_ROLE_KEY=<SERVICE_ROLE_KEY of the local stack> '
        '(see integration_test/helpers.dart)');
  }
  if (!supabaseUrl.contains('127.0.0.1') && !supabaseUrl.contains('10.0.2.2')) {
    fail('server setup only runs against the local backend, not $supabaseUrl');
  }
  return key;
}

Future<dynamic> _admin(String method, String path, [Object? body]) async {
  final key = serviceRoleKey();
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse('$supabaseUrl$path'));
    req.headers
      ..set('apikey', key)
      ..set('Authorization', 'Bearer $key')
      ..set('Prefer', 'return=representation')
      ..contentType = ContentType.json;
    if (body != null) {
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode >= 300) {
      throw StateError('$method $path: HTTP ${res.statusCode} $text');
    }
    return text.isEmpty ? null : jsonDecode(text);
  } finally {
    client.close();
  }
}

// Gives the account VIP for [days] days, like a VIP pass bought on the
// website (only the server can write profiles.vip_until).
Future<void> grantVip(String userId, {int days = 30}) async {
  final until = DateTime.now().toUtc().add(Duration(days: days));
  await _admin('PATCH', '/rest/v1/profiles?id=eq.$userId',
      {'vip_until': until.toIso8601String()});
}

// An account made on the website: confirmed email, signs in with a code.
// Returns its id. The database keeps a [password] only for an account with
// app_metadata.demo_account (migration 20261024001100), and Auth writes the
// password before app_metadata when both come in one request, so the
// password is set by a second request, like
// backend/scripts/create-demo-account.mjs does.
Future<String> createEmailAccount(String email,
    {String? password, Map<String, dynamic>? appMetadata}) async {
  final user = await _admin('POST', '/auth/v1/admin/users', {
    'email': email,
    'email_confirm': true,
    if (appMetadata != null) 'app_metadata': appMetadata,
  }) as Map<String, dynamic>;
  final id = user['id'] as String;
  if (password != null) {
    await _admin('PUT', '/auth/v1/admin/users/$id', {'password': password});
  }
  return id;
}

// Same account as backend/scripts/create-demo-account.mjs makes for App
// Store review: confirmed email, a password, long VIP. Returns its id.
Future<String> createDemoAccount(String email, String password,
    {int days = 365}) async {
  final id = await createEmailAccount(email,
      password: password, appMetadata: {'demo_account': true});
  await grantVip(id, days: days);
  return id;
}

Future<void> deleteUser(String userId) async {
  await _admin('DELETE', '/auth/v1/admin/users/$userId');
}

// Confirms the email of an account as if its owner had entered the code
// from the email (a "Сохранить аккаунт" or a sign-in with a code).
Future<void> confirmEmail(String userId) async {
  await _admin('PUT', '/auth/v1/admin/users/$userId', {'email_confirm': true});
}

// A request to the public Auth API with the publishable key only, as anyone
// on the internet can send it. Returns the HTTP status and the JSON body.
Future<(int, Map<String, dynamic>)> publicAuth(
    String path, Map<String, dynamic> body) async {
  final client = HttpClient();
  try {
    final req =
        await client.postUrl(Uri.parse('$supabaseUrl/auth/v1/$path'));
    req.headers
      ..set('apikey', supabaseAnonKey)
      ..contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode(body)));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    final json = text.isEmpty ? null : jsonDecode(text);
    return (
      res.statusCode,
      json is Map<String, dynamic> ? json : <String, dynamic>{}
    );
  } finally {
    client.close();
  }
}

// The id of the account with this email, or null.
Future<String?> userIdByEmail(String email) async {
  final data = await _admin('GET',
          '/auth/v1/admin/users?filter=${Uri.encodeQueryComponent(email)}')
      as Map<String, dynamic>;
  final users = (data['users'] as List).cast<Map<String, dynamic>>();
  return users
      .where((u) => (u['email'] as String?)?.toLowerCase() == email)
      .map((u) => u['id'] as String)
      .firstOrNull;
}

Future<bool> userExists(String userId) async {
  try {
    await _admin('GET', '/auth/v1/admin/users/$userId');
    return true;
  } on StateError catch (e) {
    if (e.message.contains('HTTP 404')) {
      return false;
    }
    rethrow;
  }
}

// record_consent() rows (152-FZ consent log) matching a PostgREST filter,
// newest first; only the server reads the whole log.
Future<List<Map<String, dynamic>>> consentRows(String filter) async {
  final rows = await _admin(
      'GET',
      '/rest/v1/consents?$filter'
          '&select=user_id,consent_type,document_version,granted,source,created_at'
          '&order=id.desc') as List;
  return rows.cast<Map<String, dynamic>>();
}

Future<List<Map<String, dynamic>>> consentRowsOf(String userId) =>
    consentRows('user_id=eq.$userId');

// ---------------------------------------------------------------- dramas

// Rows of the local catalog, read or written with the service-role key
// (tests only touch dramas they create).
Future<List<Map<String, dynamic>>> adminSelect(String pathAndQuery) async =>
    (await _admin('GET', '/rest/v1/$pathAndQuery') as List)
        .cast<Map<String, dynamic>>();

Future<List<Map<String, dynamic>>> adminInsert(
        String table, List<Map<String, dynamic>> rows) async =>
    (await _admin('POST', '/rest/v1/$table', rows) as List)
        .cast<Map<String, dynamic>>();

Future<void> adminDelete(String table, String filter) async {
  await _admin('DELETE', '/rest/v1/$table?$filter');
}

Future<dynamic> adminRpc(String function, Map<String, dynamic> args) =>
    _admin('POST', '/rest/v1/rpc/$function', args);

// ---------------------------------------------------------------- reader mode

// Words and widgets that must never appear in reader mode (iOS): coins,
// prices, stores, top-up / buy / pay wording, discounts, daily check-in
// bonus (Russian, plus the old Vietnamese and English wording).
final _commerceWords = RegExp(
    r'монет|₽|магазин|купи|покуп|пополн|оплат|(?<!\p{L})цен|(?<!\p{L})руб|'
    r'баланс|бонус|подар|скидк|дешевл|'
    r'(?<!\p{L})xu(?!\p{L})|nạp|(?<!\p{L})mua(?!\p{L})|giá|điểm danh|khôi phục|'
    r'giao dịch|price|coin|store|buy|purchase',
    caseSensitive: false,
    unicode: true);

// Every text in the widget tree, kept-alive tabs included.
List<String> _allTexts() => find
    .byWidgetPredicate((w) => w is RichText || w is EditableText)
    .evaluate()
    .map((e) => switch (e.widget) {
          RichText(:final text) => text.toPlainText(),
          EditableText(:final controller) => controller.text,
          _ => '',
        })
    .toList();

// Checks every text and the coin icon. [where] names the screen in the
// failure message.
void expectNoCommerce(String where) {
  final texts = _allTexts().where((t) => _commerceWords.hasMatch(t)).toList();
  expect(texts, isEmpty, reason: 'commerce text on $where');
  expect(find.byIcon(Icons.monetization_on), findsNothing,
      reason: 'coin icon on $where');
}

// Texts left untranslated: Vietnamese letters, Chinese characters, the
// English words the original UI had, or "VIP" / "email" in Latin letters
// (168-FZ: Russian words in the UI).
final _untranslated = RegExp(
    r'[ăâđêôơưĂÂĐÊÔƠƯạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ]|'
    r'[\u4e00-\u9fff]|'
    r'(?<!\p{L})(New|TOP|Delete|Settings|Theme|Congratulations|Ad|VIP|'
    r'[Ee]-?mail)(?!\p{L})',
    unicode: true);

// The whole UI on screen (and in kept-alive tabs) is Russian.
void expectRussianOnly(String where) {
  final texts = _allTexts().where((t) => _untranslated.hasMatch(t)).toList();
  expect(texts, isEmpty, reason: 'untranslated text on $where');
}
