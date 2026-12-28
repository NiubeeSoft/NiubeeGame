#!/bin/sh
# Fetches the pinned wgpu-native prebuilt libraries into niubee.host's vendor
# dirs (kept out of git because they are large binaries). Idempotent.
set -eu
DIR=$(cd "$(dirname "$0")/.." && pwd)
V="v29.0.1.1"
BASE="https://github.com/gfx-rs/wgpu-native/releases/download/$V"

fetch() { # fetch <asset> <dest-dir>
    asset="$1"
    dest="$2"
    if [ -d "$dest/include" ]; then
        echo "skip $dest (already present)"
        return 0
    fi
    mkdir -p "$dest"
    tmp=$(mktemp -d)
    # Retry on transient GitHub errors (same failure class that reddened CI
    # twice; contributors hitting a 503 on the first setup step deserve better
    # than a cryptic curl error).
    ok=0
    for i in 1 2 3 4 5; do
        if curl -fsSL "$BASE/$asset" -o "$tmp/w.zip"; then ok=1; break; fi
        echo "download attempt $i failed; retrying in 10s..."
        sleep 10
    done
    if [ "$ok" != "1" ]; then
        echo "error: download failed after 5 attempts: $BASE/$asset" >&2
        rm -rf "$tmp"
        exit 1
    fi
    unzip -q -o "$tmp/w.zip" -d "$dest"
    # Prefer the DLL import library under the plain name (see ci.yml note).
    if [ -f "$dest/lib/wgpu_native.dll.lib" ]; then
        cp "$dest/lib/wgpu_native.dll.lib" "$dest/lib/wgpu_native.lib"
    fi
    rm -rf "$tmp"
    echo "fetched $asset -> $dest"
}

fetch wgpu-macos-aarch64-release.zip "$DIR/packages/niubee.host/vendor"
fetch wgpu-windows-x86_64-msvc-release.zip "$DIR/packages/niubee.host/vendor-win"
fetch wgpu-linux-x86_64-release.zip "$DIR/packages/niubee.host/vendor-linux"