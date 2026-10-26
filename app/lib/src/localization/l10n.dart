import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'app_localizations.dart';

export 'app_localizations.dart';

// The app is Russian only. The texts live in app_ru.arb; the Dart classes
// next to it are generated from it (flutter gen-l10n, also run by
// flutter pub get / build).
const appLocale = Locale('ru');

extension AppLocalizationsContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

extension AppLocalizationsFormat on AppLocalizations {
  // Play, like and comment counters: 950, "1,2 тыс.", "12,3 тыс.",
  // "125 тыс.", "3,4 млн": three significant digits, at most one decimal, so
  // they fit under the icons. (The order matters: significantDigits last.)
  String compactCount(int value) => (NumberFormat.compact(locale: localeName)
        ..maximumFractionDigits = 1
        ..significantDigits = 3)
      .format(value);
}
