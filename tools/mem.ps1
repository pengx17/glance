$ErrorActionPreference = 'Continue'
$p = Get-Process bob -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "*\Programs\WindowsBob\bob.exe" } | Select-Object -First 1
if (-not $p) { "bob not running"; exit 1 }
$c1 = $p.TotalProcessorTime.TotalMilliseconds
Start-Sleep 10
$p.Refresh()
$c2 = $p.TotalProcessorTime.TotalMilliseconds
"pid $($p.Id) up since $($p.StartTime)"
"working set $([int]($p.WorkingSet64 / 1MB)) MB, private $([int]($p.PrivateMemorySize64 / 1MB)) MB, handles $($p.HandleCount), threads $($p.Threads.Count)"
"cpu over 10 s idle: $([int]($c2 - $c1)) ms"
try {
  $s = (Get-Counter "\GPU Process Memory(pid_$($p.Id)*)\Dedicated Usage" -ErrorAction Stop).CounterSamples | Measure-Object -Property CookedValue -Sum
  "gpu dedicated $([int]($s.Sum / 1MB)) MB"
} catch { "gpu counter: $($_.Exception.Message)" }
"autostart value present: $([bool](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name WindowsBob -ErrorAction SilentlyContinue))"
Get-ChildItem (Join-Path $env:APPDATA 'WindowsBob') | ForEach-Object { "$($_.Name) $($_.Length)" }
