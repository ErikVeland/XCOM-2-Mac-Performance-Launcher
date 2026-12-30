#!/bin/zsh
set -eu
cd -- "$(dirname -- "$0")"
: "${BUILD_EXPORT:?Managed build lease required}"
: "${BUILD_SCRATCH:?Managed build lease required}"
: "${BUILD_RECEIPTS:?Managed build lease required}"
APP="$BUILD_EXPORT/XCOM 2 Performance Launcher.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD_SCRATCH/SwiftCache"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Frameworks"
if [[ "${XCOM_REUSE_ACCELERATOR:-0}" == 1 ]]; then
  test -f "$BUILD_RECEIPTS/accelerator-build.sha256"
  test "$(cat "$BUILD_RECEIPTS/accelerator-core-tests.log")" = PASS
  test -s "$BUILD_RECEIPTS/accelerator-loader-test.log"
  shasum -a 256 -c "$BUILD_RECEIPTS/accelerator-build.sha256"
else
  ./accelerator/build.sh
fi
cp "$BUILD_SCRATCH/Accelerator/XCOM2MetalAccelerator.dylib" "$APP/Contents/Frameworks/XCOM2MetalAccelerator.dylib"
shasum -a 256 "$APP/Contents/Frameworks/XCOM2MetalAccelerator.dylib" | awk '{print $1}' > "$APP/Contents/Resources/MetalAccelerator.sha256"
cp accelerator/MIMALLOC-LICENSE.txt "$APP/Contents/Resources/MIMALLOC-LICENSE.txt"
/usr/bin/swiftc -target arm64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift Metal.swift Mods.swift Play.swift App.swift Tests.swift -o "$BUILD_SCRATCH/launcher-arm64"
/usr/bin/swiftc -target x86_64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift Metal.swift Mods.swift Play.swift App.swift Tests.swift -o "$BUILD_SCRATCH/launcher-x86_64"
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
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --verify-mod-inventory "$XCOM_VERIFY_LOCAL_APP" "$XCOM_VERIFY_LOCAL_SUPPORT" > "$BUILD_RECEIPTS/mod-inventory-proof.log"
fi
if [[ "${XCOM_STAGE_PLAY_VERIFY:-0}" == 1 && -n "${XCOM_VERIFY_LOCAL_APP:-}" && -n "${XCOM_VERIFY_LOCAL_SUPPORT:-}" ]]; then
  mkdir -p "$BUILD_SCRATCH/PlayFixture"
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --stage-play-verify "$XCOM_VERIFY_LOCAL_APP" "$XCOM_VERIFY_LOCAL_SUPPORT" "$BUILD_SCRATCH/PlayFixture" > "$BUILD_RECEIPTS/play-staging-proof.log"
fi
if [[ -n "${XCOM_VERIFY_EXISTING_STAGE:-}" && -n "${XCOM_VERIFY_LOCAL_APP:-}" && -n "${XCOM_VERIFY_LOCAL_SUPPORT:-}" ]]; then
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --verify-play-storage "$XCOM_VERIFY_LOCAL_APP" "$XCOM_VERIFY_LOCAL_SUPPORT" "$XCOM_VERIFY_EXISTING_STAGE" > "$BUILD_RECEIPTS/play-storage-proof.log"
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --stage-metal-verify "$XCOM_VERIFY_LOCAL_APP" "$XCOM_VERIFY_LOCAL_SUPPORT" "$XCOM_VERIFY_EXISTING_STAGE" > "$BUILD_RECEIPTS/metal-stage-proof.log"
fi
if [[ -n "${XCOM_VERIFY_LOCAL_SUPPORT:-}" ]]; then
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --verify-metal-preferences "$XCOM_VERIFY_LOCAL_SUPPORT/Preferences Data" > "$BUILD_RECEIPTS/metal-preferences.log"
fi
/usr/bin/lipo -archs "$APP/Contents/MacOS/XCOM2PerformanceLauncher"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
shasum -a 256 Engine.swift Metal.swift Mods.swift Play.swift App.swift Tests.swift Icon.swift Info.plist build.sh README.md LICENSE accelerator/accel.c accelerator/core.c accelerator/accel.h accelerator/test_core.c accelerator/loader_probe.c accelerator/build.sh accelerator/MIMALLOC-LICENSE.txt > "$BUILD_RECEIPTS/source.sha256"
shasum -a 256 "$APP/Contents/MacOS/XCOM2PerformanceLauncher" "$APP/Contents/Info.plist" "$APP/Contents/Resources/LauncherIcon.icns" "$APP/Contents/Frameworks/XCOM2MetalAccelerator.dylib" "$APP/Contents/Resources/MetalAccelerator.sha256" > "$BUILD_RECEIPTS/app.sha256"
printf '%s\n' "$APP"
