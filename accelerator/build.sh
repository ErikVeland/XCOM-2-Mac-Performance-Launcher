#!/bin/zsh
set -eu
cd -- "$(dirname -- "$0")"
: "${BUILD_SCRATCH:?Managed scratch required}"
: "${BUILD_RECEIPTS:?Managed receipts required}"
: "${MIMALLOC_ARCHIVE:?Supply upstream mimalloc v2.2.4 archive; see README}"
OUT="$BUILD_SCRATCH/Accelerator"
mkdir -p "$OUT"
EXPECTED=754a98de5e2912fddbeaf24830f982b4540992f1bab4a0a8796ee118e0752bda
test "$(shasum -a 256 "$MIMALLOC_ARCHIVE" | awk '{print $1}')" = "$EXPECTED"
/usr/bin/tar -xzf "$MIMALLOC_ARCHIVE" -C "$OUT"
MI="$OUT/mimalloc-2.2.4"
CC=(/usr/bin/clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -fvisibility=hidden -fno-omit-frame-pointer "-ffile-prefix-map=$MI=third_party/mimalloc-2.2.4" "-fmacro-prefix-map=$MI=third_party/mimalloc-2.2.4" "-fdebug-prefix-map=$MI=third_party/mimalloc-2.2.4" "-ffile-prefix-map=$PWD=accelerator" "-fmacro-prefix-map=$PWD=accelerator" -I "$MI/include")
"${CC[@]}" -dynamiclib -Wl,-install_name,@rpath/XCOM2MetalAccelerator.dylib -o "$OUT/XCOM2MetalAccelerator.dylib" accel.c core.c "$MI/src/static.c"
"${CC[@]}" -o "$OUT/accel-test" test_core.c core.c "$MI/src/static.c"
"$OUT/accel-test" > "$BUILD_RECEIPTS/accelerator-core-tests.log"
"${CC[@]}" -o "$OUT/loader-probe" loader_probe.c
# Reproduce the launcher handoff through seatbelt and /usr/bin/env, with no game profile.
env -u X2A -u X2A_DIR -u DYLD_INSERT_LIBRARIES /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/env "DYLD_INSERT_LIBRARIES=$OUT/XCOM2MetalAccelerator.dylib" "$OUT/loader-probe" > "$BUILD_RECEIPTS/accelerator-loader-test.log"
# Refuse any private build path or accidental personal/game data in built accelerator.
if /usr/bin/strings "$OUT/XCOM2MetalAccelerator.dylib" | grep -E '/Users/|/Volumes/|/mnt/attach|Campaign [0-9]+|SteamLibrary/'; then
  echo 'Private path or data marker in accelerator. Public build refused.' >&2
  exit 1
fi
/usr/bin/shasum -a 256 "$OUT/XCOM2MetalAccelerator.dylib" "$OUT/accel-test" > "$BUILD_RECEIPTS/accelerator-build.sha256"
