param(
  [string]$Version = "0.1.0"
)
# A portable zip of the Release build: bob.exe, README.md and the uninstall script, in out\dist\WindowsBob-<Version>-win-x64.zip.
# Not signed (no Authenticode certificate yet: SmartScreen warns on first run), no installer, no updater.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root "out\Release\bob.exe"
if (-not (Test-Path $exe)) { throw "not built: $exe (scripts\build.ps1 -Configuration Release)" }
$stage = Join-Path $root "out\dist\WindowsBob"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item $exe $stage
Copy-Item (Join-Path $root "README.md") $stage
Copy-Item (Join-Path $root "scripts\uninstall.ps1") $stage
$zip = Join-Path $root "out\dist\WindowsBob-$Version-win-x64.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path "$stage\*" -DestinationPath $zip
$hash = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLower()
"$zip ($((Get-Item $zip).Length) bytes)"
"sha256 $hash"
