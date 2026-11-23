param(
  [string]$Configuration = "Release",
  [switch]$Loose,
  [string]$Dest = "C:\Users\pengx\Documents\GitHub\windows-bob"
)
# Development helper: the working copy this runs in (a synced mirror whose path is too long for moon's C output, past
# MAX_PATH) copied into the checkout at $Dest, built there, its build log copied back here (out\).
$ErrorActionPreference = "Stop"
$src = (Get-Location).Path
$began = Get-Date
foreach ($d in "app", "scripts", "assets", "packaging", "patches", "tools") {
  if (Test-Path "$src\$d") {
    robocopy "$src\$d" "$Dest\$d" /MIR /NJH /NJS /NFL /NDL /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy $d failed ($LASTEXITCODE)" }
  }
}
foreach ($f in "stillfail.lock", ".gitignore", ".gitattributes", "README.md") {
  if (Test-Path "$src\$f") { Copy-Item -Force "$src\$f" "$Dest\$f" }
}
$env:MBUI_WEBVIEW2_FROM = "C:/Users/pengx/Documents/GitHub/pinshot/deps/stillfail/libs/mbui/out/webview2"
$argList = "-NoProfile -ExecutionPolicy Bypass -File `"$Dest\scripts\build.ps1`" -Configuration $Configuration"
if ($Loose) { $argList += " -Loose" }
New-Item -ItemType Directory -Force "$Dest\out" | Out-Null
$o = "$Dest\out\sync-build.stdout.txt"
$e = "$Dest\out\sync-build.stderr.txt"
# (its output to files, and only it waited for: helpers the linker leaves running hold no pipe of ours)
$p = Start-Process -FilePath "powershell.exe" -ArgumentList $argList -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
$null = $p.Handle
$p.WaitForExit()
$code = $p.ExitCode
Get-Content $o, $e -ErrorAction SilentlyContinue
# (MSVC's link leaves its telemetry helper, vctip.exe, running for minutes: one started by this build ended now, or
# the task that ran it is not over till it goes)
Get-CimInstance Win32_Process -Filter "Name='vctip.exe'" | Where-Object { $_.CreationDate -ge $began } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Force "$src\out" | Out-Null
Copy-Item -Force "$Dest\out\build-$Configuration.log" "$src\out\" -ErrorAction SilentlyContinue
if ($code -eq 0) { Get-Item "$Dest\out\$Configuration\bob.exe" | ForEach-Object { "exe: $($_.FullName) $($_.Length) bytes" } }
exit $code
