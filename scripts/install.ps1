param(
  [ValidateSet("Debug", "Release")]
  [string]$Configuration = "Release",
  [switch]$NoStart
)
# Installs the build (out\<Configuration>\bob.exe) for this person: %LOCALAPPDATA%\Programs\WindowsBob\bob.exe and a
# Start menu shortcut to it (what Windows search and launchers find). The one running there is asked to quit first,
# then the new one started. Both go through the Task Scheduler on the person's own desktop (PinShot's install.ps1 does
# the same): a script run by an agent or a service may sit on a desktop of its own, where a program started directly
# would run unseen (no icon) and `--quit` would find no window to tell.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root "out\$Configuration\bob.exe"
if (-not (Test-Path $src)) { throw "not built: $src (scripts\build.ps1 -Configuration $Configuration)" }
$dir = Join-Path $env:LOCALAPPDATA "Programs\WindowsBob"
$exe = Join-Path $dir "bob.exe"
New-Item -ItemType Directory -Force $dir | Out-Null

function On-Desktop([string]$what) {
  $ErrorActionPreference = "Continue"
  schtasks /create /tn WindowsBobInstall /tr $what /sc once /st 00:00 /it /f 2>$null | Out-Null
  schtasks /run /tn WindowsBobInstall | Out-Null
  Start-Sleep -Milliseconds 800
  schtasks /delete /tn WindowsBobInstall /f | Out-Null
}

$running = @(Get-CimInstance Win32_Process -Filter "Name='bob.exe'" | Where-Object { $_.ExecutablePath -eq $exe })
if ($running) {
  On-Desktop "`"$exe`" --quit"
  foreach ($p in $running) {
    $proc = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
    if ($proc -and -not $proc.WaitForExit(5000)) { throw "Windows Bob ($($p.ProcessId)) did not quit" }
  }
}
Copy-Item -Force $src $exe

$lnk = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Windows Bob.lnk"
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$s.TargetPath = $exe
$s.WorkingDirectory = $dir
$s.IconLocation = "$exe,0"
$s.Description = "Windows Bob: translate the selected text (Ctrl+Alt+T)"
$s.Save()
Write-Host "installed: $exe ($((Get-Item $exe).Length) bytes)"
Write-Host "shortcut:  $lnk"

if (-not $NoStart) {
  $log = Join-Path $env:APPDATA "WindowsBob\bob.log"
  $before = if (Test-Path $log) { (Get-Item $log).Length } else { 0 }
  On-Desktop "`"$exe`""
  Start-Sleep 3
  if (Test-Path $log) {
    $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
    $null = $fs.Seek($before, 'Begin')
    $said = (New-Object IO.StreamReader($fs)).ReadToEnd()
    $fs.Close()
    Write-Host $said
    if ($said -notmatch "icon shown") { Write-Warning "started, but its icon is not in the notification area (see the log above)" }
  } else {
    Write-Warning "no log yet: $log"
  }
}
