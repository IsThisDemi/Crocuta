# Links Flutter's plugins for Windows with junctions.
#
# Flutter links each plugin in windows\flutter\ephemeral\.plugin_symlinks
# with a symlink of the form \\?\C:\...: on some Windows PCs it can't be
# traversed ("File not found"), CMake can't find the plugin's windows
# folder and the build stops — before libmpv gets replaced, so media_kit's
# one stayed, without AutoMix's filters. A junction to the same folder
# can always be traversed.
#
# The list of plugins and their folders comes from
# .flutter-plugins-dependencies, which flutter pub get writes. It is
# called by build_windows.ps1, before flutter build.
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$deps = Join-Path $Root '.flutter-plugins-dependencies'
if (-not (Test-Path $deps)) { return }
$plugins = (Get-Content $deps -Raw | ConvertFrom-Json).plugins.windows
$dir = Join-Path $Root 'windows\flutter\ephemeral\.plugin_symlinks'
New-Item -ItemType Directory -Force $dir | Out-Null

$made = 0
foreach ($p in $plugins) {
  $link = Join-Path $dir $p.name
  $target = $p.path.TrimEnd('\', '/')
  # Already traversable: leave it alone.
  if (Test-Path (Join-Path $link 'pubspec.yaml')) { continue }
  if (Test-Path $link) { cmd /c rmdir "$link" | Out-Null }
  New-Item -ItemType Junction -Path $link -Target $target | Out-Null
  $made++
}
if ($made -gt 0) { Write-Host "==> $made plugins linked with a junction" }
