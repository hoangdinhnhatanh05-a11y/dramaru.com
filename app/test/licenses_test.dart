import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the VideoOne NOTICE and Apache license are listed in the app',
      () async {
    registerAppLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    final ours =
        entries.where((e) => e.packages.contains('BytePlus VideoOne')).single;
    final text = ours.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('BytePlus VideoOne'));
    expect(text, contains('Copyright (c) BytePlus Pte. Ltd.'));
    expect(text, contains('Apache License'));
    expect(text, contains('TERMS AND CONDITIONS'));
  });
}
