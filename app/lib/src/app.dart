import 'package:flutter/material.dart';
import 'localization/l10n.dart';
import 'settings/settings_controller.dart';
import 'pages/start_gate.dart';
import 'solutions/minidrama/pages/drama_player.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'config.dart';
import 'theme.dart';
import 'pages/store_page.dart';
import 'pages/search_page.dart';
import 'pages/transactions_page.dart';
import 'pages/notifications_page.dart';
import 'widgets/screen_protection_boundary.dart';
import 'widgets/app_config_gate.dart';
import 'service/playback_scope.dart';

/// The Widget that configures your application.
class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    required this.settingsController,
  });

  final SettingsController settingsController;

  @override
  Widget build(BuildContext context) {
    // Glue the SettingsController to the MaterialApp.
    //
    // The ListenableBuilder Widget listens to the SettingsController for changes.
    // Whenever the user updates their settings, the MaterialApp is rebuilt.
    return ListenableBuilder(
        listenable: settingsController,
        builder: (BuildContext context, Widget? child) {
          return ScreenUtilInit(
              designSize: const Size(375, 812),
              minTextAdapt: true,
              splitScreenMode: true,
              // Use builder only if you need to use library outside ScreenUtilInit context
              builder: (_, Widget? child) {
                return GlobalLoaderOverlay(
                  overlayColor: Colors.transparent,
                  child: MaterialApp(
                    navigatorObservers: [playbackRouteObserver],
                    debugShowCheckedModeBanner: false,
                    builder: (context, child) => ScreenProtectionBoundary(
                        child: AppConfigGate(
                            child: child ?? const SizedBox.shrink())),
                    // Providing a restorationScopeId allows the Navigator built by the
                    // MaterialApp to restore the navigation stack when a user leaves and
                    // returns to the app after it has been killed while running in the
                    // background.
                    restorationScopeId: 'app',

                    // Russian only, whatever the device language: the app
                    // texts (AppLocalizations, from app_ru.arb) and the
                    // Material / Cupertino texts (back button, text
                    // selection menu, date pickers).
                    localizationsDelegates:
                        AppLocalizations.localizationsDelegates,
                    locale: appLocale,
                    supportedLocales: AppLocalizations.supportedLocales,

                    // The appTitle is defined in app_ru.arb in the
                    // localization directory.
                    onGenerateTitle: (BuildContext context) =>
                        context.l10n.appTitle,

                    // Define a light and dark color theme. Then, read the user's
                    // preferred ThemeMode (light, dark, or system default) from the
                    // SettingsController to display the correct theme.
                    theme: appTheme,
                    darkTheme: appTheme,
                    themeMode: ThemeMode.dark,

                    // Define a function to handle named routes in order to support
                    // Flutter web url navigation and deep linking.
                    onGenerateRoute: (RouteSettings routeSettings) {
                      return MaterialPageRoute<void>(
                        settings: routeSettings,
                        builder: (BuildContext context) {
                          // Disabled features cannot be opened through a route name.
                          switch (routeSettings.name) {
                            case NotificationsPage.routeName:
                              return const NotificationsPage();
                            case StorePage.routeName when purchasesEnabled:
                              return const StorePage();
                            case SearchPage.routeName:
                              return const SearchPage();
                            case TransactionsPage.routeName
                                when coinWalletEnabled:
                              return const TransactionsPage();
                            case DramaPlayerView.routeName:
                              return const DramaPlayerView();
                            // home, behind the first-launch consent screen
                            default:
                              return const StartGate();
                          }
                        },
                      );
                    },
                  ),
                );
              });
        });
  }
}
