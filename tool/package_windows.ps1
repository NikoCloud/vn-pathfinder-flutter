# Builds VN Pathfinder for Windows and packages it into dist\:
#   VN-Pathfinder-<version>-windows-portable.zip   always
#   VN-Pathfinder-<version>-windows-setup.exe      if Inno Setup 6 is installed
#
# Usage, from anywhere:  powershell -File tool\package_windows.ps1 [-SkipBuild] [-Dev]
#
# -Dev makes a development build instead: portable only, named with the commit,
# keeping its data in %APPDATA%\VN Pathfinder Dev (copied from the normal folder
# on its first start) and never offering app updates, so it runs beside a
# released copy without touching it.
param([switch]$SkipBuild, [switch]$Dev)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo

$versionLine = Select-String -Path 'lib\services\app_update_service.dart' -Pattern "const appVersion = '([^']+)'"
$version = $versionLine.Matches[0].Groups[1].Value
if ($Dev) {
  $commit = (git rev-parse --short HEAD).Trim()
  $version = "$version-dev-$commit"
}
Write-Host "Packaging VN Pathfinder $version"

if (-not $SkipBuild) {
  if ($Dev) {
    flutter build windows --release --dart-define=VNPF_DEV=true
  } else {
    flutter build windows --release
  }
  if ($LASTEXITCODE -ne 0) { throw 'flutter build failed' }
}

# Remote play's host (native\remote_play, Rust). Built without the dev
# feature even for -Dev: the shipped host only runs when the app starts it.
# webrtc's abseil include paths cross MSVC's 260-character limit under the
# repo-local native\remote_play\target, and cl.exe answers C1083. A short
# target dir keeps every compiled path under it.
if (-not $env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR = Join-Path $repo '.rp-target' }
$rpTarget = $env:CARGO_TARGET_DIR
$rpExe = Join-Path $rpTarget 'release\remote_play.exe'
if (-not $SkipBuild) {
  # Panic messages carry source paths, and the crates sit under the user's
  # folder, so without this the shipped file names the Windows account.
  # These replace the flags in .cargo\config.toml, so crt-static is repeated.
  $cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
  $env:CARGO_ENCODED_RUSTFLAGS = @(
    '-C', 'target-feature=+crt-static',
    "--remap-path-prefix=$env:USERPROFILE=~", "--remap-path-prefix=$repo=repo", "--remap-path-prefix=$cargoHome=cargo"
  ) -join [char]0x1f
  Push-Location 'native\remote_play'
  cargo build --release
  $ok = $LASTEXITCODE -eq 0
  Pop-Location
  if (-not $ok) { throw 'remote play build failed' }
}
if (-not (Test-Path $rpExe)) { throw "No remote play host at $rpExe (build it with cargo build --release in native\remote_play)" }

$release = 'build\windows\x64\runner\Release'
if (-not (Test-Path "$release\vn_pathfinder.exe")) { throw "No build found at $release" }

$dist = Join-Path $repo 'dist'
$app = Join-Path $dist 'app'
if (Test-Path $app) { Remove-Item $app -Recurse -Force }
New-Item -ItemType Directory -Force $app | Out-Null
Copy-Item "$release\*" $app -Recurse
Copy-Item $rpExe $app

# Flutter apps need the Visual C++ runtime, which not every PC has. These three
# files sit next to the exe so the app runs without a separate install.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  Copy-Item "$env:WINDIR\System32\$dll" $app
}

# A release must not name the Windows account that built it. The app and its
# plugins keep the path they were built in, so build releases from a folder
# outside the user's own.
if (-not $Dev) {
  $latin1 = [Text.Encoding]::GetEncoding(28591)
  $userPath = [regex]::Escape($env:USERPROFILE).Replace('\\', '[\\/]+')
  $named = Get-ChildItem $app -Recurse -File | Where-Object {
    $bytes = [IO.File]::ReadAllBytes($_.FullName)
    [regex]::IsMatch($latin1.GetString($bytes), $userPath, 'IgnoreCase')
  }
  if ($named) { throw "These files contain your user folder's path: $($named.Name -join ', ')" }
}

$zip = Join-Path $dist "VN-Pathfinder-$version-windows-portable.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path "$app\*" -DestinationPath $zip
Write-Host "Portable: $zip ($([math]::Round((Get-Item $zip).Length / 1MB)) MB)"

if ($Dev) {
  Write-Host 'Development build: no installer.'
  return
}

$iscc = @(
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if ($iscc) {
  & $iscc "/DAppVersion=$version" 'installer\vn_pathfinder.iss'
  if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed' }
  Write-Host "Installer: $dist\VN-Pathfinder-$version-windows-setup.exe"
} else {
  Write-Host 'Inno Setup 6 not found, so the installer was skipped.'
}
