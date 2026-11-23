param([string]$Build = "C:\Users\pengx\Documents\GitHub\glance\out\Release\glance.exe", [string]$Out = "$PWD\shots")
# How a model's answer shows as it comes, end to end with no key: the installed Glance quit for a while, a test run of
# the build started with settings of its own (GLANCE_DATA_DIR) naming tools/mock-sse.ps1 as its OpenAI-compatible
# service, the driver's "stream" phase filmed, then the test run quit and the installed one started again.
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$installed = Join-Path $env:LOCALAPPDATA "Programs\Glance\glance.exe"
$data = Join-Path $env:TEMP "glance-stream-test"
New-Item -ItemType Directory -Force $data | Out-Null
Remove-Item "$data\cache.json" -ErrorAction SilentlyContinue
@'
{
  "provider": "openai",
  "openai": { "base_url": "http://127.0.0.1:18080/v1", "model": "mock-stream", "api_key_env": "", "api_key": "not-a-key" }
}
'@ | Set-Content -Encoding UTF8 "$data\config.json"
$mock = Start-Process powershell -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$here\mock-sse.ps1`"", "-Requests", "2" -PassThru -WindowStyle Hidden
Start-Sleep -Milliseconds 800
& $installed --quit
Start-Sleep -Milliseconds 800
$env:GLANCE_DATA_DIR = $data
$test = Start-Process $Build -PassThru
Start-Sleep -Seconds 3
Remove-Item Env:GLANCE_DATA_DIR
try {
  & stillfail-job screen powershell -NoProfile -ExecutionPolicy Bypass -File "$here\drive.ps1" -Phase stream -Out $Out
} finally {
  "--- test run's log"
  Get-Content -Encoding UTF8 "$data\glance.log" -Tail 12
  $env:GLANCE_DATA_DIR = $data
  & $Build --quit
  Remove-Item Env:GLANCE_DATA_DIR
  Start-Sleep -Milliseconds 800
  if (-not $test.HasExited) { Stop-Process -Id $test.Id -Force }
  if (-not $mock.HasExited) { Stop-Process -Id $mock.Id -Force }
  schtasks /create /tn GlanceRestart /tr "`"$installed`"" /sc once /st 00:00 /it /f 2>$null | Out-Null
  schtasks /run /tn GlanceRestart | Out-Null
  Start-Sleep -Milliseconds 800
  schtasks /delete /tn GlanceRestart /f | Out-Null
  "installed one running again: $(@(Get-CimInstance Win32_Process -Filter "Name='glance.exe'" | Where-Object { $_.ExecutablePath -eq $installed }).Count)"
}
