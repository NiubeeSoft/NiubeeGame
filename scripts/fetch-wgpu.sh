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
    curl -fsSL "$BASE/$asset" -o "$tmp/w.zip"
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