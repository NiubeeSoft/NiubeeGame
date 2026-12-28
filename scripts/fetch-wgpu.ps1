# Windows mirror of scripts/fetch-wgpu.sh: pulls the pinned wgpu-native
# prebuilts into niubee.host's vendor dirs (kept out of git - large binaries).
# Idempotent: skips a target whose include/ dir already exists.
#
#   powershell -ExecutionPolicy Bypass -File scripts\fetch-wgpu.ps1          # windows only
#   powershell -ExecutionPolicy Bypass -File scripts\fetch-wgpu.ps1 -All      # all targets
param(
    [switch]$All
)
$ErrorActionPreference = "Stop"
$Dir = Split-Path -Parent $PSScriptRoot
$V = "v29.0.1.1"
$Base = "https://github.com/gfx-rs/wgpu-native/releases/download/$V"

function Fetch($Asset, $Dest) {
    if (Test-Path (Join-Path $Dest "include")) {
        Write-Host "skip $Dest (already present)"
        return
    }
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    $tmp = Join-Path $env:TEMP ("wgpu-" + [System.Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    # Retry on transient GitHub errors (same failure class that reddened CI twice).
    $ok = $false
    for ($i = 1; $i -le 5; $i++) {
        try {
            Invoke-WebRequest -Uri "$Base/$Asset" -OutFile (Join-Path $tmp "w.zip")
            $ok = $true
            break
        } catch {
            Write-Host "download attempt $i failed: $_; retrying in 10s..."
            Start-Sleep -Seconds 10
        }
    }
    if (-not $ok) { throw "download failed after 5 attempts: $Base/$Asset" }
    Expand-Archive -Path (Join-Path $tmp "w.zip") -DestinationPath $Dest
    # Prefer the DLL import library under the plain name (see ci.yml note).
    $dllLib = Join-Path $Dest "lib\wgpu_native.dll.lib"
    if (Test-Path $dllLib) { Copy-Item $dllLib (Join-Path $Dest "lib\wgpu_native.lib") -Force }
    Remove-Item -Recurse -Force $tmp
    Write-Host "fetched $Asset -> $Dest"
}

Fetch "wgpu-windows-x86_64-msvc-release.zip" (Join-Path $Dir "packages\niubee.host\vendor-win")
if ($All) {
    Fetch "wgpu-macos-aarch64-release.zip" (Join-Path $Dir "packages\niubee.host\vendor")
    Fetch "wgpu-linux-x86_64-release.zip" (Join-Path $Dir "packages\niubee.host\vendor-linux")
    Fetch "wgpu-android-aarch64-release.zip" (Join-Path $Dir "packages\niubee.host\vendor-android")
}
Write-Host "done."