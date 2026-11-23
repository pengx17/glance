param(
  [string]$Build = "C:\Users\pengx\Documents\GitHub\glance\out\Release\glance.exe",
  [string]$Out = "$PWD\shots",
  # mock: tools/mock-sse.ps1, no key; deepseek: DeepSeek itself, its key from DEEPSEEK_API_KEY (this environment's or
  # the person's)
  [ValidateSet("mock", "deepseek")]
  [string]$Provider = "mock",
  [int]$FilmMs = 0,
  # stream: a paragraph; rich: a page's heading, paragraphs and a list with code, copied as HTML for its shape; long:
  # that twice over, taller than the card may be
  [ValidateSet("stream", "rich", "long")]
  [string]$Phase = "stream"
)
# How a model's answer shows as it comes, end to end: the installed Glance quit for a while, a test run of the build
# started with settings of its own (GLANCE_DATA_DIR) naming tools/mock-sse.ps1 as its OpenAI-compatible service (or
# DeepSeek, the key only in this process's environment, never in a file), the driver's "stream" phase filmed, then the
# test run quit and the installed one started again.
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
# (the screen taken through stillfail-job, which waits till no one else is using it; where this runs outside a job of
# the station's, as a command given a key is, it cannot wait: driven only where no one has touched the keyboard or the
# mouse for half a minute)
$job = Join-Path $env:USERPROFILE ".stillfail\jobs\bin\stillfail-job.cmd"
if (-not $env:STILLFAIL_JOB_SCREEN) {
  Add-Type 'using System; using System.Runtime.InteropServices; public static class Idle { [StructLayout(LayoutKind.Sequential)] public struct L { public uint cb; public uint t; } [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref L l); public static long Ms() { var l = new L(); l.cb = 8; GetLastInputInfo(ref l); return (long)(uint)Environment.TickCount - l.t; } }'
  $idle = [Idle]::Ms()
  if ($idle -lt 30000) { throw "someone is using this machine (last input $idle ms ago): not driving it" }
  "no one at this machine for $([int]($idle / 1000)) s"
}
$installed = Join-Path $env:LOCALAPPDATA "Programs\Glance\glance.exe"
$data = Join-Path $env:TEMP "glance-stream-test"
New-Item -ItemType Directory -Force $data | Out-Null
Remove-Item "$data\cache.json" -ErrorAction SilentlyContinue
$mock = $null
if ($Provider -eq "deepseek") {
  # (Glance reads it from its own environment, else from the person's: HKCU\Environment, as setx leaves it)
  if (-not $env:DEEPSEEK_API_KEY -and -not [Environment]::GetEnvironmentVariable("DEEPSEEK_API_KEY", "User")) { throw "DEEPSEEK_API_KEY is not set" }
  '{ "provider": "deepseek", "deepseek": { "api_key_env": "DEEPSEEK_API_KEY", "api_key": "" } }' | Set-Content -Encoding UTF8 "$data\config.json"
  if (-not $FilmMs) { $FilmMs = 7000 }
} else {
  @'
{
  "provider": "openai",
  "openai": { "base_url": "http://127.0.0.1:18080/v1", "model": "mock-stream", "api_key_env": "", "api_key": "not-a-key" }
}
'@ | Set-Content -Encoding UTF8 "$data\config.json"
  $mock = Start-Process powershell -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$here\mock-sse.ps1`"", "-Requests", "2" -PassThru -WindowStyle Hidden
  Start-Sleep -Milliseconds 800
  if (-not $FilmMs) { $FilmMs = 2600 }
}
& $installed --quit
Start-Sleep -Milliseconds 800
$env:GLANCE_DATA_DIR = $data
$test = Start-Process $Build -PassThru
Start-Sleep -Seconds 3
Remove-Item Env:GLANCE_DATA_DIR
try {
  & $job screen powershell -NoProfile -ExecutionPolicy Bypass -File "$here\drive.ps1" -Phase $Phase -Out $Out -FilmMs $FilmMs
} finally {
  "--- test run's log"
  Get-Content -Encoding UTF8 "$data\glance.log" -Tail 12
  $env:GLANCE_DATA_DIR = $data
  & $Build --quit
  Remove-Item Env:GLANCE_DATA_DIR
  Start-Sleep -Milliseconds 800
  if (-not $test.HasExited) { Stop-Process -Id $test.Id -Force }
  if ($mock -and -not $mock.HasExited) { Stop-Process -Id $mock.Id -Force }
  schtasks /create /tn GlanceRestart /tr "`"$installed`"" /sc once /st 00:00 /it /f 2>$null | Out-Null
  schtasks /run /tn GlanceRestart | Out-Null
  Start-Sleep -Milliseconds 800
  schtasks /delete /tn GlanceRestart /f | Out-Null
  "installed one running again: $(@(Get-CimInstance Win32_Process -Filter "Name='glance.exe'" | Where-Object { $_.ExecutablePath -eq $installed }).Count)"
}
