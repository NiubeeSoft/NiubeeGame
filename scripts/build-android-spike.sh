#!/bin/sh
# MA1 spike recipe / android build path (see docs/评估-Android原生宿主.md):
#   engine Blood IR + host C (__ANDROID__ branch) + shared 3D core
#   + wgpu-android prebuilt -> aarch64 ELF shared object.
#
# Why IR + manual link: `blood build --target aarch64-linux-android` is
# supported natively (needs ANDROID_NDK_HOME), but --emit staticlib is not
# offered for android and the package FFI schema has no android key yet, so
# the host C objects are compiled with the NDK clang and linked by hand.
# MA2 owns closing that packaging gap (schema extension or this script).
#
# Prereq: wgpu-android zip extracted into packages/niubee.host/vendor-android
# (include/ + lib/), same layout as the other vendor dirs.
set -eu
DIR=$(cd "$(dirname "$0")/.." && pwd)
NDK="${ANDROID_NDK_HOME:-$HOME/ndk/android-ndk-r27c}"
case "$(uname -s)" in
    Darwin) HOSTTRIPLE=darwin ;;
    *) HOSTTRIPLE=linux ;;
esac
CLANG="$NDK/toolchains/llvm/prebuilt/$HOSTTRIPLE-x86_64/bin/aarch64-linux-android26-clang"
export ANDROID_NDK_HOME="$NDK"
V="$DIR/packages/niubee.host/vendor-android"
if [ ! -d "$V/include" ]; then
    echo "error: $V/include missing - extract wgpu-android-aarch64-release.zip there" >&2
    exit 1
fi
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
blood build demo.three.main --dev --target aarch64-linux-android --emit ir -o "$TMP/ir" > /dev/null
"$CLANG" -c "$DIR/packages/niubee.host/host_linux.c" -I "$V/include" -I "$DIR/packages/niubee.host" -o "$TMP/hl.o"
"$CLANG" -c "$DIR/packages/niubee.host/render3d_common.c" -I "$V/include" -I "$DIR/packages/niubee.host" -o "$TMP/rc.o"
# W5: audio device-playback foundation + AAudio backend - the spike job now
# compile+link-validates them too (same pinned NDK as the apk pipeline).
"$CLANG" -std=c11 -Wall -Wextra -Werror -c "$DIR/packages/niubee.host/audio_common.c" -I "$DIR/packages/niubee.host" -o "$TMP/ac.o"
"$CLANG" -std=c11 -Wall -Wextra -Werror -c "$DIR/packages/niubee.host/audio_aaudio.c" -I "$DIR/packages/niubee.host" -o "$TMP/aa.o"
# arc 3 wave W2: the compressed-texture validation TU (wgpu-free) — render3d_common.c's
# nh3d_upload_compressed calls texcomp_validate, so compile+link it here too.
"$CLANG" -std=c11 -Wall -Wextra -Werror -c "$DIR/packages/niubee.host/texcomp_common.c" -I "$DIR/packages/niubee.host" -o "$TMP/tc.o"
# Bionic has no separate pthread library; vulkan/dl/m/aaudio come from the sysroot.
"$CLANG" -shared -o "$TMP/spike-android.so" "$TMP"/ir/*.ll "$TMP/hl.o" "$TMP/rc.o" "$TMP/ac.o" "$TMP/aa.o" "$TMP/tc.o" \
    -L "$V/lib" -lwgpu_native -ldl -lvulkan -lm -laaudio
file "$TMP/spike-android.so"
cp "$TMP/spike-android.so" "${ANDROID_SPIKE_OUT:-/tmp/spike-android.so}"
echo "android spike link OK -> ${ANDROID_SPIKE_OUT:-/tmp/spike-android.so}"