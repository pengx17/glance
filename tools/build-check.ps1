param([string]$Dest = "C:\Users\pengx\Documents\GitHub\glance")
# Development helper: both builds (tools/sync-build.ps1, Release then Debug, every warning an error), then each one's
# --selftest, its last line and any FAIL printed. Exits 1 where a build or a check failed.
$ErrorActionPreference = "Continue"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$bad = 0
foreach ($c in "Release", "Debug") {
  & "$here\sync-build.ps1" -Configuration $c -Dest $Dest
  if ($LASTEXITCODE -ne 0) { "build $c failed"; exit 1 }
}
foreach ($c in "Release", "Debug") {
  # (a windowed program: PowerShell neither waits for it nor reads what it prints unless started so)
  $o = Join-Path $env:TEMP "glance-selftest-$c.txt"
  $p = Start-Process -FilePath "$Dest\out\$c\glance.exe" -ArgumentList "--selftest" -NoNewWindow -Wait -PassThru -RedirectStandardOutput $o
  $r = @(Get-Content -Encoding UTF8 $o)
  "$c selftest: $($r[-1]) (exit $($p.ExitCode))"
  $r | Where-Object { "$_" -like "FAIL*" }
  if ($p.ExitCode -ne 0) { $bad = 1 }
}
exit $bad
