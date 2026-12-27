#!/bin/sh
# Runs a command with wgpu-native's dylib reachable (the niubee.host package
# links it via lib_dirs; the runtime search path needs this hint when the
# binary sits outside the vendor tree).
DIR=$(cd "$(dirname "$0")/.." && pwd)
export DYLD_LIBRARY_PATH="$DIR/packages/niubee.host/vendor/lib${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
exec "$@"
