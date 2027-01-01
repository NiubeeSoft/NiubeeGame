#!/bin/sh
# Runs a command with wgpu-native's dylib reachable (the niubee.host package
# links it via lib_dirs; the runtime search path needs this hint when the
# binary sits outside the vendor tree). Both loader variables are exported so
# the same wrapper serves macOS (DYLD_LIBRARY_PATH, vendor/lib) and Linux CI
# (LD_LIBRARY_PATH, vendor-linux/lib - the bench job's fetched wgpu tree);
# the unused variable is harmless on each platform.
DIR=$(cd "$(dirname "$0")/.." && pwd)
export DYLD_LIBRARY_PATH="$DIR/packages/niubee.host/vendor/lib${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
export LD_LIBRARY_PATH="$DIR/packages/niubee.host/vendor-linux/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$@"
