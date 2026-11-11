import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Shown instead of an endless white launch screen when a startup step before
// the app itself throws. «Повторить» runs the startup again.
class StartupFailedApp extends StatelessWidget {
  const StartupFailedApp({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: appLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            key: const Key('startup-failed'),
            backgroundColor: Colors.black,
            body: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.error_outline,
                        size: 48, color: Colors.white),
                    const SizedBox(height: 20),
                    Text(context.l10n.startupFailed,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: kMuted)),
                    const SizedBox(height: 24),
                    FilledButton(
                        onPressed: onRetry, child: Text(context.l10n.retry)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
