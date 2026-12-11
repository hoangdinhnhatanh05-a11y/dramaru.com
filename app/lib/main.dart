import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'src/app.dart';
import 'src/licenses.dart';
import 'src/config.dart';
import 'src/localization/l10n.dart';
import 'src/settings/settings_controller.dart';
import 'src/settings/settings_service.dart';
import 'package:flutter/services.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/secure_session_storage.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_runtime.dart';
import 'package:phim_ngan_ai/src/service/screen_protection_service.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/progress_sync.dart';
import 'package:phim_ngan_ai/src/service/app_config_service.dart';
import 'package:phim_ngan_ai/src/service/timeout_http_client.dart';
import 'package:phim_ngan_ai/src/widgets/startup_failed.dart';
import 'package:logger/logger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final MyApp app;
  try {
    app = await _start();
  } catch (error, stack) {
    // a failed step must not leave the white launch screen up for good
    Logger().e('startup failed', error: error, stackTrace: stack);
    runApp(const StartupFailedApp(onRetry: main));
    return;
  }
  runApp(app);
}

Future<MyApp> _start() async {
  registerAppLicenses();
  // The whole app, including playback, stays upright in portrait.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await screenProtection.initialize();
  // dates and numbers formatted without an explicit locale are Russian too
  Intl.defaultLocale = appLocale.languageCode;
  await initializeDateFormatting(appLocale.languageCode);
  final settingsController = SettingsController(SettingsService());
// 隐藏状态栏和导航栏
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Load the user's preferred theme while the splash screen is displayed.
  // This prevents a sudden theme change when the app is first displayed.
  await settingsController.loadSettings();

  // A build without --dart-define-from-file has no anon key and would only
  // surface later as a silent "cannot connect" wall; fail at startup instead.
  if (supabaseAnonKey.isEmpty) {
    throw StateError(
        'SUPABASE_ANON_KEY is empty: build with --dart-define-from-file=env/<name>.json');
  }

  await Supabase.initialize(
    url: supabaseUrl,
    anonKey: supabaseAnonKey,
    // no request waits for the OS timeout (75 s to minutes) or forever
    httpClient: TimeoutHttpClient(),
    postgrestOptions:
        const PostgrestClientOptions(requestTimeout: Duration(seconds: 15)),
    // tokens go to the keystore/keychain, not plaintext SharedPreferences (R2-1)
    authOptions:
        FlutterAuthClientOptions(localStorage: SecureSessionLocalStorage()),
  );
  // one-time: move a session saved by the old plaintext storage, nobody signs out
  await migrateLegacySession(Supabase.instance.client.auth);
  await validateRestoredSession(Supabase.instance.client.auth);
  // no account is created here: the start screen asks for consent to the
  // processing of personal data first (see StartGate)
  await consent.load();
  account.bindAuth();
  account.startWalletSync();
  // forced / offered update and maintenance (platform + build number only)
  appConfig.start();
  await progressSync.initialize();
  await reminders.initialize();
  reminderRuntime.start();

  // The app listens to the SettingsController for changes, then passes it
  // further down to the SettingsView.
  return MyApp(settingsController: settingsController);
}
