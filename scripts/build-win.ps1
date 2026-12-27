#Requires -Version 5
<#
.SYNOPSIS
  Builds win-demo.exe for Windows (x64) and stages it beside wgpu_native.dll.

.DESCRIPTION
  Local equivalent of the CI `build-win` job. For a fresh clone it fetches the
  pinned wgpu-native into packages\niubee.host\vendor-win (if absent) and, if the
  Blood compiler is not already on PATH, installs it to a temp dir for this
  session. Then it builds win.demo.main for windows-x64 and copies
  wgpu_native.dll next to the exe.

  Prerequisites: Visual Studio Build Tools ("Desktop development with C++").
  Network access is only needed when wgpu-native / Blood must be downloaded.

.EXAMPLE
  .\scripts\build-win.ps1
  .\win-demo.exe
#>
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

# Placeholder dirs so the macOS FFI section's paths validate on Windows.
New-Item -ItemType Directory -Force -Path "packages\niubee.host\vendor\include", "packages\niubee.host\vendor\lib" | Out-Null

# --- wgpu-native (pinned) ---------------------------------------------------
$WgpuVersion = "v29.0.1.1"
if (-not (Test-Path "packages\niubee.host\vendor-win\lib\wgpu_native.dll")) {
    Write-Host "Fetching wgpu-native $WgpuVersion ..."
    $tmp = Join-Path $env:TEMP "niubee-wgpu"
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    Invoke-WebRequest -Uri "https://github.com/gfx-rs/wgpu-native/releases/download/$WgpuVersion/wgpu-windows-x86_64-msvc-release.zip" -OutFile "$tmp\wgpu.zip"
    Expand-Archive -Path "$tmp\wgpu.zip" -DestinationPath "$tmp\wgpu" -Force
    # Link against the DLL import library, not the static lib: the static one
    # embeds Rust std objects needing ntdll/profile symbols.
    Copy-Item "$tmp\wgpu\lib\wgpu_native.dll.lib" "$tmp\wgpu\lib\wgpu_native.lib" -Force
    if (Test-Path "packages\niubee.host\vendor-win") { Remove-Item -Recurse -Force "packages\niubee.host\vendor-win" }
    Copy-Item -Recurse -Force "$tmp\wgpu" "packages\niubee.host\vendor-win"
} else {
    Write-Host "vendor-win already present; skipping wgpu-native fetch."
}

# --- Blood compiler ---------------------------------------------------------
if (-not (Get-Command blood -ErrorAction SilentlyContinue)) {
    Write-Host "blood not on PATH; installing to a temp dir for this session ..."
    $BloodVersion = "0.0.25"
    $btmp = Join-Path $env:TEMP "niubee-blood"
    if (Test-Path $btmp) { Remove-Item -Recurse -Force $btmp }
    New-Item -ItemType Directory -Force -Path $btmp | Out-Null
    Invoke-WebRequest -Uri "https://github.com/anomalyco/blood/releases/download/v$BloodVersion/blood-$BloodVersion-windows-x86_64.zip" -OutFile "$btmp\blood.zip"
    Expand-Archive -Path "$btmp\blood.zip" -DestinationPath "$btmp\blood" -Force
    $exe = Get-ChildItem -Recurse -Filter "blood.exe" "$btmp\blood" | Select-Object -First 1
    if (-not $exe) { throw "blood.exe not found in archive" }
    $env:PATH = "$($exe.DirectoryName);$env:PATH"
}

# --- Build ------------------------------------------------------------------
blood --version
blood pkg fetch
blood build win.demo.main --target windows-x64 -o win-demo.exe
Copy-Item "packages\niubee.host\vendor-win\lib\wgpu_native.dll" "." -Force
Write-Host ""
Write-Host "Built win-demo.exe (keep wgpu_native.dll in the same folder). Run: .\win-demo.exe"