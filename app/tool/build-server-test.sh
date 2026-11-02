#!/usr/bin/env bash
# Build installable Android test APK and/or the iOS Simulator app against the live server.
set -euo pipefail
app_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
target="${1:-all}"
case "$target" in android|ios-simulator|all) ;; *) echo 'Usage: build-server-test.sh [android|ios-simulator|all]' >&2; exit 2 ;; esac
node "$app_dir/tool/sync-server-config.mjs"
cd "$app_dir"
mkdir -p build/server-test
if [[ "$target" == android || "$target" == all ]]; then
  if [[ -z "${JAVA_HOME:-}" && -x /opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home/bin/java ]]; then
    export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
  fi
  flutter build apk --release --dart-define-from-file=env/server-android.json
  cp build/app/outputs/flutter-apk/app-release.apk build/server-test/dramaru-android-test.apk
  shasum -a 256 build/server-test/dramaru-android-test.apk > build/server-test/dramaru-android-test.apk.sha256
fi
if [[ "$target" == ios-simulator || "$target" == all ]]; then
  # Keep Xcode's Simulator signing: the Keychain needs app identity entitlements.
  flutter build ios --simulator --dart-define-from-file=env/server-ios.json
  codesign --verify --deep --strict build/ios/iphonesimulator/Runner.app
  node tool/verify-simulator-keychain.mjs build/ios/iphonesimulator/Runner.app
  ditto -c -k --sequesterRsrc --keepParent build/ios/iphonesimulator/Runner.app build/server-test/dramaru-ios-simulator.zip
  shasum -a 256 build/server-test/dramaru-ios-simulator.zip > build/server-test/dramaru-ios-simulator.zip.sha256
fi
printf '\nTest builds: %s/build/server-test\n' "$app_dir"
