#!/bin/sh
# MA2: build the signed android smoke APK WITHOUT Gradle (transparent, cacheable,
# no gradle distribution download in CI). Pipeline:
#   1. native lib: blood engine IR + host C (__ANDROID__ branch) + shared 3D
#      core + wgpu-android prebuilt -> libniubee.so (arm64-v8a), bundled with
#      libwgpu_native.so;
#   2. javac + d8 -> classes.dex;
#   3. aapt2 link (manifest only) -> apk skeleton;
#   4. assemble classes.dex + lib/, zipalign, apksigner (debug keystore).
#
# Env: ANDROID_NDK_HOME (default ~/ndk/android-ndk-r27c),
#      ANDROID_HOME or ANDROID_SDK_ROOT (build-tools;34.0.0 + platforms;android-34),
#      JDK tools on PATH (javac/keytool/apksigner), blood on PATH.
# Output: ${ANDROID_APK_OUT:-/tmp/niubee-smoke.apk}
set -eu
DIR=$(cd "$(dirname "$0")/.." && pwd)
APP="$DIR/experiments/android-smoke"
NDK="${ANDROID_NDK_HOME:-$HOME/ndk/android-ndk-r27c}"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
case "$(uname -s)" in
    Darwin) HT=darwin ;;
    *) HT=linux ;;
esac
CC="$NDK/toolchains/llvm/prebuilt/$HT-x86_64/bin/aarch64-linux-android26-clang"
V="$DIR/packages/niubee.host/vendor-android"
BT="$SDK/build-tools/34.0.0"
PLATFORM="$SDK/platforms/android-34/android.jar"
OUT="${ANDROID_APK_OUT:-/tmp/niubee-smoke.apk}"
for p in "$CC" "$BT/aapt2" "$BT/d8" "$BT/zipalign" "$BT/apksigner" "$PLATFORM"; do
    [ -e "$p" ] || { echo "error: missing prerequisite: $p" >&2; exit 1; }
done
[ -d "$V/include" ] || { echo "error: $V/include missing (wgpu-android zip)" >&2; exit 1; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# 1) native library
export ANDROID_NDK_HOME="$NDK"
blood build demo.three.main --dev --target aarch64-linux-android --emit ir -o "$TMP/ir" > /dev/null
"$CC" -c "$APP/native/android_app.c" -o "$TMP/app.o"
"$CC" -c "$DIR/packages/niubee.host/host_linux.c" -I "$V/include" -I "$DIR/packages/niubee.host" -o "$TMP/hl.o"
"$CC" -c "$DIR/packages/niubee.host/render3d_common.c" -I "$V/include" -I "$DIR/packages/niubee.host" -o "$TMP/rc.o"
# W5: the audio device-playback foundation (ring/registry/null backend) + the
# AAudio backend ("aaudio", registered as the Android platform default by its
# load-time constructor). Both compile warning-clean under the pinned NDK; the
# strict flags pin that here in CI too. libaaudio is already linked below (the
# MA4 smoke beep used it before the engine backend existed).
"$CC" -std=c11 -Wall -Wextra -Werror -c "$DIR/packages/niubee.host/audio_common.c" -I "$DIR/packages/niubee.host" -o "$TMP/ac.o"
"$CC" -std=c11 -Wall -Wextra -Werror -c "$DIR/packages/niubee.host/audio_aaudio.c" -I "$DIR/packages/niubee.host" -o "$TMP/aa.o"
# arc 3 wave W2: the compressed-texture validation TU (wgpu-free, audio-D8 precedent)
# — render3d_common.c's nh3d_upload_compressed calls texcomp_validate, so the shared
# TU must compile+link here too (the manual android build does not use package.blood c_sources).
"$CC" -std=c11 -Wall -Wextra -Werror -c "$DIR/packages/niubee.host/texcomp_common.c" -I "$DIR/packages/niubee.host" -o "$TMP/tc.o"
mkdir -p "$TMP/lib/arm64-v8a"
# Bionic has no separate pthread library; vulkan/dl/m come from the sysroot.
"$CC" -shared -o "$TMP/lib/arm64-v8a/libniubee.so" "$TMP"/ir/*.ll "$TMP/app.o" "$TMP/hl.o" "$TMP/rc.o" "$TMP/ac.o" "$TMP/aa.o" "$TMP/tc.o" \
    -L "$V/lib" -lwgpu_native -ldl -lvulkan -lm -laaudio
cp "$V/lib/libwgpu_native.so" "$TMP/lib/arm64-v8a/"

# 2) java -> dex
mkdir -p "$TMP/classes" "$TMP/dexout"
javac -source 8 -target 8 -classpath "$PLATFORM" -d "$TMP/classes" "$APP/java/niubee/smoke/MainActivity.java"
# d8's --output takes a DIRECTORY (it writes classes.dex inside it).
"$BT/d8" --release --lib "$PLATFORM" --output "$TMP/dexout" \
    "$TMP/classes/niubee/smoke/MainActivity.class"

# 3) manifest -> apk skeleton. MA5: versionName synced from git tags so the
# APK always carries the release it was built at (fallback 0.0.0).
VER=$(git -C "$DIR" describe --tags --always 2>/dev/null | sed 's/^v//' || echo 0.0.0)
sed "s/@VERSION@/$VER/g" "$APP/AndroidManifest.xml" > "$TMP/AndroidManifest.xml"
"$BT/aapt2" link -o "$TMP/base.apk" -I "$PLATFORM" --manifest "$TMP/AndroidManifest.xml"

# 4) assemble
cd "$TMP"
cp "$TMP/dexout/classes.dex" "$TMP/classes.dex"
zip -q base.apk classes.dex
zip -qr base.apk lib

# 5) align + sign with a throwaway debug keystore
"$BT/zipalign" -f 4 base.apk aligned.apk
keytool -genkeypair -keystore "$TMP/debug.keystore" -storepass android -alias androiddebugkey \
    -keypass android -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" > /dev/null 2>&1
"$BT/apksigner" sign --ks "$TMP/debug.keystore" --ks-pass pass:android --key-pass pass:android \
    --out "$OUT" aligned.apk
echo "apk OK -> $OUT"