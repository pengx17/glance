param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [switch]$Loose
)

# Builds Windows Bob into out\<Configuration>\bob.exe. Needs Visual Studio 2022 with C++ (MSVC), Git for Windows
# (Git Bash) and MoonBit (moon) on PATH, as PinShot's build does.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$vcvars = "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
if (-not (Test-Path $vcvars)) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($vs) { $vcvars = Join-Path $vs "VC\Auxiliary\Build\vcvars64.bat" }
    }
}
if (-not (Test-Path $vcvars)) { throw "Visual Studio C++ tools (vcvars64.bat) not found" }
$bash = "C:\Program Files\Git\bin\bash.exe"
$mode = if ($Configuration -eq "Release") { "release" } else { "debug" }
$strictVal = if ($Loose) { "0" } else { "1" }
$out = Join-Path $root "out"
New-Item -ItemType Directory -Force $out | Out-Null
# (run through a .cmd whose output goes to a file, and only that cmd waited for: the linker leaves helpers of its own
# running a while (vctip.exe), which would hold a pipe to this script open and keep it waiting)
$cmdFile = Join-Path $out "build-$Configuration.cmd"
$shellLog = Join-Path $out "build-$Configuration.shell.txt"
@"
@call "$vcvars" >nul
@set MODE=$mode
@set STRICT=$strictVal
@"$bash" "$root\scripts\build.sh" > "$shellLog" 2>&1
@exit /b %ERRORLEVEL%
"@ | Set-Content -Encoding ASCII $cmdFile
$p = Start-Process -FilePath "cmd.exe" -ArgumentList "/c", "`"$cmdFile`"" -NoNewWindow -PassThru
$null = $p.Handle
$p.WaitForExit()
if (Test-Path $shellLog) { Get-Content $shellLog }
exit $p.ExitCode
