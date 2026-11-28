param(
  [string]$Build = "C:\Users\pengx\Documents\GitHub\glance\out\Release\glance.exe",
  [string]$Out = "$PWD\shots",
  [ValidateSet("popup", "settings", "all")]
  [string]$Phase = "all",
  [string]$Provider = "deepseek",
  [int]$FilmMs = 4500,
  [switch]$Force,
  # (its windows kept off the screens and photographed with PrintWindow: nothing shows, so no one need be away; the
  # popup's acrylic, the system's, is not in such a photograph)
  [switch]$Offscreen,
  # (the shortcut the test run's settings name: "" none)
  [string]$Hotkey = "Ctrl+Alt+T",
  [string]$Tag = ""
)
# A test run of the build beside the person's own Glance (GLANCE_TEST_ID: its own name, no icon, no shortcut; its own
# settings in GLANCE_DATA_DIR), looked at without touching the keyboard or the mouse: the popup brought up by
# `glance.exe --text` where the pointer is, filmed as the translation comes; each tab of the settings window opened
# without taking the keyboard and photographed. Only where no one has touched this machine for half a minute.
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public static class L {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] struct LII { public uint cb; public uint t; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LII l);
  public static long IdleMs() { var l = new LII(); l.cb = 8; GetLastInputInfo(ref l); return (long)(uint)Environment.TickCount - l.t; }
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr p);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);
  public static List<IntPtr> Of(uint pid) {
    var o = new List<IntPtr>();
    EnumWindows((h, p) => { uint q; GetWindowThreadProcessId(h, out q); if (q == pid && IsWindowVisible(h)) o.Add(h); return true; }, IntPtr.Zero);
    return o;
  }
  public static string Title(IntPtr h) { var s = new StringBuilder(256); GetWindowText(h, s, 256); return s.ToString(); }
  public static int Cloaked(IntPtr h) { int v; DwmGetWindowAttribute(h, 14, out v, 4); return v; }
}
"@
[void][L]::SetProcessDPIAware()
[void][L]::SetThreadDpiAwarenessContext([IntPtr](-4))
function Log([string]$s) { "{0:HH:mm:ss.fff} {1}" -f (Get-Date), $s }
if (-not $Force -and -not $Offscreen) {
  $idle = [L]::IdleMs()
  if ($idle -lt 30000) { throw "someone is using this machine (last input $idle ms ago): not looking now" }
  Log "no one at this machine for $([int]($idle / 1000)) s"
}
if ($Hotkey -eq "none") { $Hotkey = "" }
$data = Join-Path $env:TEMP "glance-look"
New-Item -ItemType Directory -Force $data | Out-Null
Remove-Item "$data\cache.json" -ErrorAction SilentlyContinue
Remove-Item "$data\glance.log" -ErrorAction SilentlyContinue
@"
{ "provider": "$Provider", "hotkey": "$Hotkey", "cache": false, "deepseek": { "api_key_env": "DEEPSEEK_API_KEY", "api_key": "" } }
"@ | Set-Content -Encoding UTF8 "$data\config.json"
$env:GLANCE_TEST_ID = "look"
$env:GLANCE_DATA_DIR = $data
if ($Offscreen) { $env:GLANCE_TEST_OFFSCREEN = "1" }

function Start-Test([string[]]$argv) {
  if ($argv) { $p = Start-Process $Build -ArgumentList $argv -PassThru } else { $p = Start-Process $Build -PassThru }
  Start-Sleep -Milliseconds 2500
  return $p
}
function Stop-Test($p) {
  & $Build --quit
  Start-Sleep -Milliseconds 800
  if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
}
function Shot-Screen([string]$name, $r) {
  $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
  $bmp = New-Object System.Drawing.Bitmap $w, $h
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($r.Left, $r.Top, 0, 0, (New-Object System.Drawing.Size $w, $h))
  $g.Dispose()
  $bmp.Save((Join-Path $Out $name), [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  Log "shot $name ${w}x$h"
}
function Shot-Window([string]$name, [IntPtr]$h) {
  $r = New-Object L+RECT
  [void][L]::GetWindowRect($h, [ref]$r)
  $w = $r.Right - $r.Left; $hh = $r.Bottom - $r.Top
  $bmp = New-Object System.Drawing.Bitmap $w, $hh
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $dc = $g.GetHdc()
  $ok = [L]::PrintWindow($h, $dc, 2)
  $g.ReleaseHdc($dc)
  $g.Dispose()
  $bmp.Save((Join-Path $Out $name), [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  Log "window shot $name ${w}x$hh ok=$ok"
}

try {
  if ($Phase -in "popup", "all") {
    $p = Start-Test @()
    $words = "Good tools stay out of the way. Select a sentence in any window, press the shortcut, and its translation shows up right beside your pointer.`n`nThe card opens at once and the answer streams in, typed out at the pace the pieces come. Lists keep their shape:`n`n- paragraphs and line breaks`n- inline ``code`` and **bold**"
    Add-Type -AssemblyName System.Windows.Forms
    $pt = [System.Windows.Forms.Cursor]::Position
    $area = New-Object L+RECT
    $area.Left = $pt.X - 120; $area.Top = $pt.Y - 40; $area.Right = $pt.X + 720; $area.Bottom = $pt.Y + 720
    $t = [Diagnostics.Stopwatch]::StartNew()
    & $Build --text $words
    if ($Offscreen) {
      $i = 0
      $times = @()
      $pop = [IntPtr]::Zero
      while ($t.ElapsedMilliseconds -lt $FilmMs) {
        if ($pop -eq [IntPtr]::Zero) {
          foreach ($h in [L]::Of([uint32]$p.Id)) {
            $r = New-Object L+RECT; [void][L]::GetWindowRect($h, [ref]$r)
            if ($r.Left -le -31000 -and ($r.Right - $r.Left) -gt 100 -and ($r.Bottom - $r.Top) -lt 1400 -and ($r.Right - $r.Left) -lt 600) { $pop = $h }
          }
        }
        if ($pop -ne [IntPtr]::Zero) {
          Shot-Window ("film-{0:D3}.png" -f $i) $pop | Out-Null
          $times += $t.ElapsedMilliseconds
          $i++
        }
        Start-Sleep -Milliseconds 60
      }
      $times -join "`n" | Set-Content -Encoding ASCII (Join-Path $Out "film-times.txt")
      Log "film (off the screens): $i frames"
      if ($pop -ne [IntPtr]::Zero) { Shot-Window "popup.png" $pop }
      Stop-Test $p
      $t = $null
    }
    $i = 0
    $times = @()
    while ($t -and $t.ElapsedMilliseconds -lt $FilmMs) {
      Shot-Screen ("film-{0:D3}.png" -f $i) $area | Out-Null
      $times += $t.ElapsedMilliseconds
      $i++
    }
    if ($t) {
    $times -join "`n" | Set-Content -Encoding ASCII (Join-Path $Out "film-times.txt")
    Log "film: $i frames"
    foreach ($h in [L]::Of([uint32]$p.Id)) {
      $r = New-Object L+RECT; [void][L]::GetWindowRect($h, [ref]$r)
      Log ("window {0} '{1}' {2},{3} {4}x{5} cloaked {6}" -f $h, [L]::Title($h), $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top), [L]::Cloaked($h))
      if ($r.Left -gt -10000 -and ($r.Right - $r.Left) -gt 100 -and [L]::Cloaked($h) -eq 0) {
        $m = New-Object L+RECT
        $m.Left = $r.Left - 40; $m.Top = $r.Top - 40; $m.Right = $r.Right + 40; $m.Bottom = $r.Bottom + 40
        Shot-Screen "popup.png" $m
      }
    }
    Stop-Test $p
    }
  }
  if ($Phase -in "settings", "all") {
    for ($tab = 0; $tab -lt 3; $tab++) {
      $env:GLANCE_SETTINGS_TAB = "$tab"
      $p = Start-Test @("--settings")
      Start-Sleep -Milliseconds 800
      $found = $false
      foreach ($h in [L]::Of([uint32]$p.Id)) {
        $r = New-Object L+RECT; [void][L]::GetWindowRect($h, [ref]$r)
        Log ("window {0} '{1}' {2},{3} {4}x{5}" -f $h, [L]::Title($h), $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top))
        if (($r.Right - $r.Left) -gt 600 -and ($r.Bottom - $r.Top) -gt 400) { Shot-Window "settings-$tab$Tag.png" $h; $found = $true }
      }
      if (-not $found) { Log "settings window not found (tab $tab)" }
      Stop-Test $p
    }
    Remove-Item Env:GLANCE_SETTINGS_TAB
  }
} finally {
  Remove-Item Env:GLANCE_TEST_ID -ErrorAction SilentlyContinue
  Remove-Item Env:GLANCE_DATA_DIR -ErrorAction SilentlyContinue
  Remove-Item Env:GLANCE_TEST_OFFSCREEN -ErrorAction SilentlyContinue
  Get-Process glance -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Resolve-Path $Build).Path } | ForEach-Object { Stop-Process -Id $_.Id -Force }
  "--- test run's log"
  Get-Content (Join-Path $data "glance.log") -ErrorAction SilentlyContinue | Select-Object -Last 40
}
