import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// Apache-2.0 section 4: the app is derived from BytePlus VideoOne, so its
// NOTICE and the license text are shown in «Лицензии открытого ПО» next to the
// licenses Flutter collects from every package.
void registerAppLicenses() {
  LicenseRegistry.addLicense(() async* {
    final notice = await rootBundle.loadString('NOTICE');
    final license = await rootBundle.loadString('LICENSE');
    yield LicenseEntryWithLineBreaks(
        const ['DramaRU', 'BytePlus VideoOne'], '$notice\n\n$license');
  });
}
