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
mkdir -p "$BUILD_SCRATCH/Telemetry"
/usr/bin/clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -fvisibility=hidden -Werror -Wl,-install_name,@rpath/XCOM2BenchmarkTelemetry.dylib -dynamiclib "-ffile-prefix-map=$PWD=launcher" telemetry/telemetry.c -o "$BUILD_SCRATCH/Telemetry/XCOM2BenchmarkTelemetry.dylib"
/usr/bin/clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -Werror telemetry/test_events.c -o "$BUILD_SCRATCH/Telemetry/test-events"
"$BUILD_SCRATCH/Telemetry/test-events" > "$BUILD_RECEIPTS/telemetry-fixtures.log"
/usr/bin/clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -Werror telemetry/loader_probe.c -o "$BUILD_SCRATCH/Telemetry/loader-probe"
env -u X2A -u X2B_MODE -u DYLD_INSERT_LIBRARIES /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/env "DYLD_INSERT_LIBRARIES=$BUILD_SCRATCH/Telemetry/XCOM2BenchmarkTelemetry.dylib:$BUILD_SCRATCH/Accelerator/XCOM2MetalAccelerator.dylib" "$BUILD_SCRATCH/Telemetry/loader-probe" > "$BUILD_RECEIPTS/telemetry-loader-proof.log"
Q="$BUILD_SCRATCH/Telemetry/XCOM2Benchmark-$(/usr/bin/uuidgen)"
mkdir -p "$Q/Stock/Telemetry"
printf 'XCOM2Benchmark portable beta\n' > "$Q/owner"
printf 'fixture' > "$Q/BenchmarkInput.save"
if (cd "$Q/Stock" && env -u X2A -u DYLD_INSERT_LIBRARIES /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/env "DYLD_INSERT_LIBRARIES=$BUILD_SCRATCH/Telemetry/XCOM2BenchmarkTelemetry.dylib" X2B_MODE=qualification-v1 "X2B_DIR=$Q/Stock/Telemetry" "X2B_INPUT=$Q/BenchmarkInput.save" X2B_VARIANT=stock "$BUILD_SCRATCH/Telemetry/loader-probe"); then
  echo "Observer failed to refuse non-game fixture" >&2; exit 1
else
  test "$?" = 78
fi
grep -q 'refused_image' "$Q/Stock/Telemetry/events.tsv"
printf 'PASS: actual dylib refused unsupported executable before game hooks\n' >> "$BUILD_RECEIPTS/telemetry-loader-proof.log"
Q="$BUILD_SCRATCH/Telemetry/XCOM2Benchmark-$(/usr/bin/uuidgen)"
mkdir -p "$Q/Stock/Telemetry"
printf 'XCOM2Benchmark portable beta\n' > "$Q/owner"
printf 'fixture' > "$Q/BenchmarkInput.save"
if (cd "$Q/Stock" && env -u X2A -u DYLD_INSERT_LIBRARIES /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/env "DYLD_INSERT_LIBRARIES=$BUILD_SCRATCH/Telemetry/XCOM2BenchmarkTelemetry.dylib" X2B_MODE=diagnostic-readonly-v1 "X2B_DIR=$Q/Stock/Telemetry" "X2B_INPUT=$Q/BenchmarkInput.save" X2B_VARIANT=stock "$BUILD_SCRATCH/Telemetry/loader-probe"); then
  echo "Read-only observer failed to refuse non-game fixture" >&2; exit 1
else
  test "$?" = 78
fi
grep -q 'refused_image' "$Q/Stock/Telemetry/events.tsv"
printf 'PASS: actual read-only mode refused unsupported executable\n' >> "$BUILD_RECEIPTS/telemetry-loader-proof.log"
Q="$BUILD_SCRATCH/Telemetry/XCOM2Benchmark-$(/usr/bin/uuidgen)"
mkdir -p "$Q/Stock/Telemetry"
printf 'XCOM2Benchmark portable beta\n' > "$Q/owner"
printf 'fixture' > "$Q/BenchmarkInput.save"
if (cd "$Q/Stock" && env -u X2A -u DYLD_INSERT_LIBRARIES /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/env "DYLD_INSERT_LIBRARIES=$BUILD_SCRATCH/Telemetry/XCOM2BenchmarkTelemetry.dylib" X2B_MODE=direct-save-dispatch-v5 X2B_SELECTED_FILENAME=save_Test "X2B_DIR=$Q/Stock/Telemetry" "X2B_INPUT=$Q/BenchmarkInput.save" X2B_VARIANT=stock "$BUILD_SCRATCH/Telemetry/loader-probe"); then
  echo "Driver failed to refuse non-game fixture" >&2; exit 1
else
  test "$?" = 78
fi
grep -q 'refused_image' "$Q/Stock/Telemetry/events.tsv"
printf 'PASS: standard driver refused unsupported executable before writing any slot\n' >> "$BUILD_RECEIPTS/telemetry-loader-proof.log"
if [[ -n "${XCOM_VERIFY_LOCAL_BINARY:-}" ]]; then
  /usr/bin/python3 telemetry/verify_driver.py "$XCOM_VERIFY_LOCAL_BINARY" > "$BUILD_RECEIPTS/driver-static-proof.log"
  /usr/bin/python3 telemetry/verify_direct_save.py "$XCOM_VERIFY_LOCAL_BINARY" > "$BUILD_RECEIPTS/direct-save-static-proof.log"
fi

cp "$BUILD_SCRATCH/Telemetry/XCOM2BenchmarkTelemetry.dylib" "$APP/Contents/Frameworks/XCOM2BenchmarkTelemetry.dylib"
shasum -a 256 "$APP/Contents/Frameworks/XCOM2BenchmarkTelemetry.dylib" | awk '{print $1}' > "$APP/Contents/Resources/BenchmarkTelemetry.sha256"

/usr/bin/swiftc -target arm64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift Metal.swift Mods.swift Workshop.swift Displays.swift Play.swift GameMode.swift App.swift Tests.swift -o "$BUILD_SCRATCH/launcher-arm64"
/usr/bin/swiftc -target x86_64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift Metal.swift Mods.swift Workshop.swift Displays.swift Play.swift GameMode.swift App.swift Tests.swift -o "$BUILD_SCRATCH/launcher-x86_64"
SESSION="$APP/Contents/Helpers/XCOM 2 Game Session.app"
mkdir -p "$SESSION/Contents/MacOS"
cp SessionInfo.plist "$SESSION/Contents/Info.plist"
/usr/bin/swiftc -target arm64-apple-macosx14.0 -parse-as-library -O -module-cache-path "$BUILD_SCRATCH/SwiftCache" Engine.swift Metal.swift Mods.swift Displays.swift Play.swift GameMode.swift SessionEntry.swift -o "$SESSION/Contents/MacOS/SessionEntry"
/usr/bin/plutil -lint "$SESSION/Contents/Info.plist"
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
  "$APP/Contents/MacOS/XCOM2PerformanceLauncher" --verify-display-preferences "$XCOM_VERIFY_LOCAL_SUPPORT/Preferences Data" > "$BUILD_RECEIPTS/display-preferences.log"
fi
/usr/bin/lipo -archs "$APP/Contents/MacOS/XCOM2PerformanceLauncher"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
shasum -a 256 Engine.swift Metal.swift Mods.swift Workshop.swift Displays.swift Play.swift GameMode.swift App.swift Tests.swift Icon.swift Info.plist SessionEntry.swift SessionInfo.plist build.sh README.md LICENSE accelerator/accel.c accelerator/core.c accelerator/accel.h accelerator/test_core.c accelerator/loader_probe.c accelerator/build.sh accelerator/MIMALLOC-LICENSE.txt telemetry/telemetry.c telemetry/driver.inc telemetry/direct_save.inc telemetry/driver_state.h telemetry/verify_driver.py telemetry/verify_direct_save.py telemetry/manual_observation.inc telemetry/test_manual_receipt.py telemetry/events.h telemetry/test_events.c telemetry/loader_probe.c docs/benchmark-qualification.md > "$BUILD_RECEIPTS/source.sha256"
shasum -a 256 "$APP/Contents/MacOS/XCOM2PerformanceLauncher" "$APP/Contents/Info.plist" "$APP/Contents/Resources/LauncherIcon.icns" "$APP/Contents/Frameworks/XCOM2MetalAccelerator.dylib" "$APP/Contents/Resources/MetalAccelerator.sha256" "$SESSION/Contents/MacOS/SessionEntry" "$SESSION/Contents/Info.plist" "$APP/Contents/Frameworks/XCOM2BenchmarkTelemetry.dylib" "$APP/Contents/Resources/BenchmarkTelemetry.sha256" > "$BUILD_RECEIPTS/app.sha256"
printf '%s\n' "$APP"
