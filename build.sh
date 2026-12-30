#!/bin/zsh
set -eu
cd -- "$(dirname -- "$0")"
: "${BUILD_EXPORT:?Managed build lease required}"
: "${BUILD_SCRATCH:?Managed build lease required}"
: "${BUILD_RECEIPTS:?Managed build lease required}"
APP="$BUILD_EXPORT/XCOM 2 Performance Launcher.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD_SCRATCH/SwiftCache"
cp Info.plist "$APP/Contents/Info.plist"
/usr/bin/swiftc -target arm64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift App.swift Tests.swift -o "$BUILD_SCRATCH/launcher-arm64"
/usr/bin/swiftc -target x86_64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift App.swift Tests.swift -o "$BUILD_SCRATCH/launcher-x86_64"
/usr/bin/lipo -create "$BUILD_SCRATCH/launcher-arm64" "$BUILD_SCRATCH/launcher-x86_64" -output "$APP/Contents/MacOS/XCOM2PerformanceLauncher"
/usr/bin/swiftc -target arm64-apple-macosx14.0 -module-cache-path "$BUILD_SCRATCH/SwiftCache" Icon.swift -o "$BUILD_SCRATCH/icon-generator"
"$BUILD_SCRATCH/icon-generator" "$BUILD_SCRATCH/LauncherIcon.iconset"
/usr/bin/iconutil -c icns "$BUILD_SCRATCH/LauncherIcon.iconset" -o "$APP/Contents/Resources/LauncherIcon.icns"
"$APP/Contents/MacOS/XCOM2PerformanceLauncher" --self-test > "$BUILD_RECEIPTS/fixture-tests.log"
if [[ -n "${XCOM_VERIFY_LOCAL_BINARY:-}" ]]; then
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --verify-local-patch "$XCOM_VERIFY_LOCAL_BINARY" > "$BUILD_RECEIPTS/patch-proof.log"
fi
if [[ -n "${XCOM_VERIFY_LOCAL_APP:-}" && -n "${XCOM_VERIFY_LOCAL_SUPPORT:-}" ]]; then
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --verify-layout "$XCOM_VERIFY_LOCAL_APP" "$XCOM_VERIFY_LOCAL_SUPPORT" > "$BUILD_RECEIPTS/layout-proof.log"
fi
/usr/bin/lipo -archs "$APP/Contents/MacOS/XCOM2PerformanceLauncher"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
shasum -a 256 Engine.swift App.swift Tests.swift Icon.swift Info.plist build.sh README.md LICENSE > "$BUILD_RECEIPTS/source.sha256"
shasum -a 256 "$APP/Contents/MacOS/XCOM2PerformanceLauncher" "$APP/Contents/Info.plist" "$APP/Contents/Resources/LauncherIcon.icns" > "$BUILD_RECEIPTS/app.sha256"
printf '%s\n' "$APP"
