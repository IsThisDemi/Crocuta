# Builds Crocuta for Windows: the app, a portable zip and the installer.
#
# The twin of build_macos.sh and build_ipa.sh, to run on a Windows PC
# with Flutter and the Visual Studio Build Tools (C++):
#
#   powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 [-WithEnv]
#
# Fetches by itself what is missing and doesn't need anything installed
# system-wide: nuget.exe (for the webview plugin) and the vocals/backing
# model. The installer is built with Inno Setup, if present.
param([switch]$WithEnv)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$flutter = if ($env:FLUTTER) { $env:FLUTTER } else { "$env:USERPROFILE\development\flutter\bin\flutter.bat" }
if (-not (Test-Path $flutter)) { $flutter = 'flutter' }

# nuget.exe: the flutter_inappwebview_windows plugin calls it to
# download WebView2 and its libraries, and without it the build stops.
$tools = "$env:LOCALAPPDATA\crocuta-tools"
New-Item -ItemType Directory -Force $tools | Out-Null
if (-not (Get-Command nuget -ErrorAction SilentlyContinue)) {
  if (-not (Test-Path "$tools\nuget.exe")) {
    Write-Host '==> downloading nuget.exe'
    Invoke-WebRequest 'https://dist.nuget.org/win-x86-commandline/latest/nuget.exe' -OutFile "$tools\nuget.exe"
  }
  $env:PATH = "$tools;$env:PATH"
}

# AutoMix's vocals/backing model, if missing.
& "$PSScriptRoot\fetch_models.ps1"

# Sync is configured in the app's Settings: the default build carries
# neither address nor secret and can be given to friends. With -WithEnv
# the .env goes in as the initial value, for your own devices only.
$defines = @()
if ($WithEnv) {
  if (-not (Test-Path "$root\.env")) { throw '-WithEnv but .env is missing' }
  $defines = @('--dart-define-from-file=.env')
  Write-Host '==> using .env: build for your own devices ONLY, not to be shared'
}

# Plugin links as junctions: the symlinks Flutter creates can't be
# traversed on some PCs and CMake stops. See fix_plugin_links.ps1.
& $flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
& "$PSScriptRoot\fix_plugin_links.ps1" -Root $root

& $flutter build windows --release @defines
if ($LASTEXITCODE -ne 0) { throw 'build failed' }

$app = "$root\build\windows\x64\runner\Release"

# libmpv with the audio filters. media_kit's Windows build has only
# `equalizer`: with AutoMix's bands (`bass`, `treble`) and with `aformat`
# for the analysis and the vocal separation, the chain was rejected
# ("Audio filter initialized failed"). The shinchiro build has full ffmpeg
# and the same interface: the DLL is swapped in, pinned to a version and
# with its hash checked. It's the Windows twin of the rebuilt libmpv from
# tool/build_libmpv.sh.
$mpvTag = '20260923'
$mpvArchive = 'mpv-dev-x86_64-20260923-git-6fd80b2003.7z'
$mpvSha = '372f29c292d0c8b4ce916225739e5872e35b8e11f3f4590c285baed8ba551100'
$mpvDir = "$tools\mpv-$mpvTag"
if (-not (Test-Path "$mpvDir\libmpv-2.dll")) {
  $archive = "$tools\$mpvArchive"
  if (-not (Test-Path $archive) -or (Get-FileHash $archive -Algorithm SHA256).Hash.ToLower() -ne $mpvSha) {
    Write-Host '==> downloading libmpv with the audio filters'
    Invoke-WebRequest "https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/$mpvTag/$mpvArchive" -OutFile $archive
  }
  if ((Get-FileHash $archive -Algorithm SHA256).Hash.ToLower() -ne $mpvSha) {
    Remove-Item $archive
    throw "libmpv downloaded but the hash doesn't match: removed"
  }
  New-Item -ItemType Directory -Force $mpvDir | Out-Null
  # Windows' tar (libarchive) also reads .7z.
  tar -xf $archive -C $mpvDir libmpv-2.dll
  if ($LASTEXITCODE -ne 0) { throw 'libmpv not extracted' }
}
Copy-Item -Force "$mpvDir\libmpv-2.dll" "$app\libmpv-2.dll"
Write-Host '==> libmpv with the audio filters instead of the media_kit one' 
$version = (Select-String -Path "$root\pubspec.yaml" -Pattern '^version:\s*(\S+)').Matches[0].Groups[1].Value
# Without the build number: files are named Crocuta-1.5.0-..., like
# those of the other systems.
$version = ($version -split '\+')[0]
$out = "$root\build\windows-dist"
New-Item -ItemType Directory -Force $out | Out-Null

# The portable zip: unpack it and run Crocuta.exe.
$zip = "$out\Crocuta-$version-windows-portable.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path "$app\*" -DestinationPath $zip
Write-Host "OK: $zip"

# The installer, with Inno Setup if present (per-user install, without
# administrator rights).
$iscc = @(
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($iscc) {
  & $iscc "/DAppVersion=$version" "/DSourceDir=$app" "/DOutDir=$out" "$PSScriptRoot\windows_installer.iss"
  if ($LASTEXITCODE -ne 0) { throw 'installer not created' }
} else {
  Write-Host 'Inno Setup not found: zip only. (winget install JRSoftware.InnoSetup)'
}
