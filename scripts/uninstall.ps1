param(
  # also delete the settings, the translation cache and the log (%APPDATA%\WindowsBob)
  [switch]$Purge
)
# Removes Windows Bob for this person: quits the one running, takes away its start-with-Windows entry (the value
# WindowsBob under HKCU\...\Run, nothing else), its Start menu shortcut, the program (%LOCALAPPDATA%\Programs\WindowsBob)
# and its shader cache (%LOCALAPPDATA%\WindowsBob). The settings, the cache and the log stay unless -Purge.
$ErrorActionPreference = "Continue"
$dir = Join-Path $env:LOCALAPPDATA "Programs\WindowsBob"
$exe = Join-Path $dir "bob.exe"

$running = @(Get-CimInstance Win32_Process -Filter "Name='bob.exe'")
if ($running -and (Test-Path $exe)) {
  schtasks /create /tn WindowsBobUninstall /tr "`"$exe`" --quit" /sc once /st 00:00 /it /f 2>$null | Out-Null
  schtasks /run /tn WindowsBobUninstall | Out-Null
  Start-Sleep -Milliseconds 800
  schtasks /delete /tn WindowsBobUninstall /f | Out-Null
  foreach ($p in $running) {
    $proc = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
    if ($proc -and -not $proc.WaitForExit(5000)) { Write-Warning "bob.exe ($($p.ProcessId)) is still running: quit it from its icon, then run this again" }
  }
}

$run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
if (Get-ItemProperty -Path $run -Name WindowsBob -ErrorAction SilentlyContinue) {
  Remove-ItemProperty -Path $run -Name WindowsBob
  Write-Host "removed: start with Windows"
}
$lnk = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Windows Bob.lnk"
if (Test-Path $lnk) { Remove-Item -Force $lnk; Write-Host "removed: $lnk" }
if (Test-Path $dir) { Remove-Item -Recurse -Force $dir; Write-Host "removed: $dir" }
$shaders = Join-Path $env:LOCALAPPDATA "WindowsBob"
if (Test-Path $shaders) { Remove-Item -Recurse -Force $shaders; Write-Host "removed: $shaders" }
$data = Join-Path $env:APPDATA "WindowsBob"
if ($Purge) {
  if (Test-Path $data) { Remove-Item -Recurse -Force $data; Write-Host "removed: $data" }
} elseif (Test-Path $data) {
  Write-Host "kept: $data (settings, cache, log; -Purge deletes them)"
}
