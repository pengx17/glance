param(
  [ValidateSet("chrome", "vscode", "terminal", "film", "stream", "rich", "long")]
  [string]$Phase = "chrome",
  [string]$Out = "$PWD\shots",
  # (how long the stream phase films from the press of the keys: a real model's answer takes seconds)
  [int]$FilmMs = 2600
)
# Drives the installed Glance on this desktop for one program: a window of that program opened with English words,
# the words selected, the pointer put at their end, Ctrl+Alt+T pressed (only once that program's window is in front),
# the popup photographed, Escape pressed, the window closed. Nothing is typed anywhere else: every key goes only after
# the window in front is checked to be the one opened here.
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public static class D {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool on);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  public static List<IntPtr> Windows(uint pid) {
    var l = new List<IntPtr>();
    EnumWindows((h, x) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) l.Add(h); return true; }, IntPtr.Zero);
    return l;
  }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Title(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }
  public static void Key(byte vk, bool up) { keybd_event(vk, (byte)MapVirtualKey(vk, 0), up ? 2u : 0u, UIntPtr.Zero); }
  public static bool Front(IntPtr h) {
    IntPtr fg = GetForegroundWindow();
    uint p; uint t1 = GetWindowThreadProcessId(fg, out p); uint t2 = GetCurrentThreadId();
    AttachThreadInput(t2, t1, true);
    ShowWindow(h, 9);
    BringWindowToTop(h);
    SetForegroundWindow(h);
    AttachThreadInput(t2, t1, false);
    return GetForegroundWindow() == h;
  }
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  public static void Drag(int x0, int y0, int x1, int y1) {
    SetCursorPos(x0, y0); System.Threading.Thread.Sleep(60);
    mouse_event(2, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60);
    for (int i = 1; i <= 10; i++) { SetCursorPos(x0 + (x1 - x0) * i / 10, y0 + (y1 - y0) * i / 10); System.Threading.Thread.Sleep(25); }
    mouse_event(4, 0, 0, 0, UIntPtr.Zero);
  }
  public static int Cloaked(IntPtr h) { int v = 0; DwmGetWindowAttribute(h, 14, out v, 4); return v; }
}
"@
# (this process's coordinates the screen's own pixels: UIA's rectangles, the pointer and the photographs agree)
[void][D]::SetThreadDpiAwarenessContext([IntPtr](-4))

function Log([string]$s) { "{0:HH:mm:ss.fff} {1}" -f (Get-Date), $s }

# What the clipboard holds, as a fingerprint only (its formats and a hash of its text): never its words.
function Clip-Print {
  $d = [System.Windows.Forms.Clipboard]::GetDataObject()
  # (Glance's own mark on what it puts back, which keeps it out of the clipboard's history, left out)
  $formats = if ($d) { ($d.GetFormats($false) | Where-Object { $_ -ne 'ExcludeClipboardContentFromMonitorProcessing' } | Sort-Object) -join ',' } else { '' }
  $t = [System.Windows.Forms.Clipboard]::GetText()
  $sha = [Security.Cryptography.SHA256]::Create()
  $h = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($t))).Replace('-', '').Substring(0, 16)
  # (a picture's bytes too, where there is one: PNG and the bitmap)
  $pics = foreach ($k in 'PNG', 'DeviceIndependentBitmap') {
    $o = if ($d) { $d.GetData($k) } else { $null }
    if ($o -is [IO.MemoryStream]) {
      $b = $o.ToArray()
      "$k $($b.Length) " + [BitConverter]::ToString($sha.ComputeHash($b)).Replace('-', '').Substring(0, 16)
    }
  }
  "formats [$formats] text-sha256 $h $($pics -join ' ')"
}

function Glance-Popup([switch]$Say) {
  $glance = Get-Process glance -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $glance) { if ($Say) { Log "glance is not running" }; return $null }
  foreach ($h in [D]::Windows([uint32]$glance.Id)) {
    $r = New-Object D+RECT; [void][D]::GetWindowRect($h, [ref]$r)
    if ($Say) { Log ("glance window {0} {1} at {2},{3} {4}x{5} cloaked {6}" -f $h, [D]::Cls($h), $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top), [D]::Cloaked($h)) }
    if (($r.Right - $r.Left) -gt 50 -and [D]::Cloaked($h) -eq 0) { return @{ h = $h; r = $r } }
  }
  return $null
}

# A key pressed only where the test window is the one in front (else nothing is pressed, and the test stops).
function Key-To([IntPtr]$h, [byte[]]$keys) {
  if ([D]::GetForegroundWindow() -ne $h) { [void][D]::Front($h); Start-Sleep -Milliseconds 200 }
  if ([D]::GetForegroundWindow() -ne $h) { throw "not in front: $([D]::Cls([D]::GetForegroundWindow())) '$([D]::Title([D]::GetForegroundWindow()))'" }
  foreach ($k in $keys) { [D]::Key($k, $false) }
  Start-Sleep -Milliseconds 40
  for ($i = $keys.Length - 1; $i -ge 0; $i--) { [D]::Key($keys[$i], $true) }
}

function Wait-Window([scriptblock]$find, [int]$ms = 20000) {
  $t = [Diagnostics.Stopwatch]::StartNew()
  while ($t.ElapsedMilliseconds -lt $ms) {
    $h = & $find
    if ($h) { return $h }
    Start-Sleep -Milliseconds 200
  }
  throw "window did not come"
}

function Shot([string]$name, $rect) {
  $w = $rect.Right - $rect.Left; $h = $rect.Bottom - $rect.Top
  $bmp = New-Object System.Drawing.Bitmap $w, $h
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size $w, $h))
  $g.Dispose()
  $path = Join-Path $Out $name
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  Log "shot $path ${w}x$h"
}

# Frames of the screen's `rect` taken as fast as they come for `ms`, each with its time: what a motion looks like.
function Film([string]$name, $rect, [int]$ms, [scriptblock]$first) {
  $w = $rect.Right - $rect.Left; $h = $rect.Bottom - $rect.Top
  $bmp = New-Object System.Drawing.Bitmap $w, $h
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $t = [Diagnostics.Stopwatch]::StartNew()
  if ($first) { & $first }
  $i = 0
  $times = @()
  while ($t.ElapsedMilliseconds -lt $ms) {
    $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size $w, $h))
    $bmp.Save((Join-Path $Out ("{0}-{1:D3}.png" -f $name, $i)), [System.Drawing.Imaging.ImageFormat]::Png)
    $times += $t.ElapsedMilliseconds
    $i++
  }
  $g.Dispose(); $bmp.Dispose()
  # (each frame's moment, ms from the press, beside them: a video of them made at their own pace)
  $times -join "`n" | Set-Content -Encoding ASCII (Join-Path $Out "$name-times.txt")
  Log "film ${name}: $i frames over $ms ms"
}

function Selection-Rect {
  $el = [System.Windows.Automation.AutomationElement]::FocusedElement
  for ($i = 0; $i -lt 6 -and $el; $i++) {
    $tp = $null
    if ($el.TryGetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern, [ref]$tp)) {
      $sel = $tp.GetSelection()
      if ($sel.Length -gt 0) {
        $rs = $sel[0].GetBoundingRectangles()
        if ($rs.Length -gt 0) { return $rs }
      }
    }
    $el = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($el)
  }
  return $null
}

function Press-Hotkey([IntPtr]$h) {
  Key-To $h ([byte[]](0x11, 0x12, 0x54))
  Log "pressed Ctrl+Alt+T in $([D]::Cls($h))"
}

$appLog = Join-Path $env:APPDATA "Glance\glance.log"
$logAt = if (Test-Path $appLog) { (Get-Item $appLog).Length } else { 0 }
$tmp = Join-Path $env:TEMP "glance-drive"
New-Item -ItemType Directory -Force $tmp | Out-Null
$words = switch ($Phase) {
  # (a page's shape: a heading, a paragraph, a list with code in it, another paragraph, selected as one)
  { $_ -in "rich", "long" } { "<h2>Status</h2><p>Working, on an Apple Silicon Mac running an arm64 Linux VM (krunkit) with 1 to 6 hosted CPUs:</p><ul><li>macOS 27.2.1 boots to the desktop with auto-login in 31&ndash;48 s.</li><li>Runs as a systemd service, each run&#39;s log kept in <code>/var/log/xnulinux/</code>.</li><li>The GPU bridge gives hosted apps the host GPU (<code>Virtio-GPU Venus</code>); it is off by default (<code>GPU=off</code>).</li></ul><p>What is still a stopgap is listed in <code>docs/production.md</code>. Notably, the OS cryptex is merged into the system volume, and memory access is slower than a native VM.</p>" }
  "stream" { "A model answers piece by piece. Instead of waiting for the whole reply, the card shows each word as it arrives, typed out at the pace the pieces come, and grows a line at a time as the translation gets longer." }
  "film" { "Motion should explain, not decorate: the card rises a few points as it appears, and fades as it goes." }
  "chrome" { "Good tools stay out of the way. Select a sentence in any window, press the shortcut, and its translation shows up right beside your pointer, while the page you are reading keeps the keyboard and the selection." }
  "vscode" { "The quick brown fox jumps over the lazy dog. Clipboard fallback: when UI Automation exposes no selection, Glance copies it and puts your clipboard back." }
  default { "Terminals expose their selection through UI Automation, so Glance reads it without sending Ctrl+C." }
}
# (long: the same twice over, a card taller than it may be, its translation scrolled)
if ($Phase -eq "long") { $words = $words * 2 }
$started = @()
$target = $null
$termRects = $null
try {
  if ($Phase -in "chrome", "film", "stream", "rich", "long") {
    $html = Join-Path $tmp "page.html"
    @"
<!doctype html><html><head><meta charset="utf-8"><title>Glance test page</title>
<style>body{font:18px/1.6 'Segoe UI',sans-serif;margin:64px 96px;color:#222;background:#fafaf9}h1{font-size:26px;margin:0 0 24px}p{max-width:760px}</style></head>
<body><h1>Selected-text translation</h1><div id="p">$(if ($Phase -in "rich", "long") { $words } else { "<p>$words</p>" })</div><p style="color:#888">Second paragraph, not selected.</p>
<script>window.addEventListener('load',()=>{document.body.focus();const r=document.createRange();r.selectNodeContents(document.getElementById('p'));const s=getSelection();s.removeAllRanges();s.addRange(r);});</script>
</body></html>
"@ | Set-Content -Encoding UTF8 $html
    # (a profile of its own, made anew each time: a test Chrome left from a run before, or one of its pages offered back,
    # would take the focus or the selection from the page)
    Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" | Where-Object { $_.CommandLine -like "*glance-drive*" } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500
    $prof = Join-Path $tmp "chrome-profile"
    Remove-Item -Recurse -Force $prof -ErrorAction SilentlyContinue
    $chrome = "C:\Program Files\Google\Chrome\Application\chrome.exe"
    $p = Start-Process -FilePath $chrome -ArgumentList "--user-data-dir=`"$prof`"", "--no-first-run", "--no-default-browser-check", "--force-renderer-accessibility", "--window-position=260,140", "--window-size=2000,1180", "--new-window", "`"file:///$($html -replace '\\','/')`"" -PassThru
    $started += $p
    $target = Wait-Window {
      Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" | Where-Object { $_.CommandLine -like "*glance-drive*" -and $_.CommandLine -notlike "*--type=*" } |
        ForEach-Object { [D]::Windows([uint32]$_.ProcessId) } | Where-Object { [D]::Title($_) -like "*Glance test page*" } | Select-Object -First 1
    }
    Start-Sleep -Milliseconds 1500
  } elseif ($Phase -eq "vscode") {
    $file = Join-Path $tmp "notes.txt"
    $words | Set-Content -Encoding UTF8 $file
    $prof = Join-Path $tmp "vscode-profile"
    $code = Join-Path $env:LOCALAPPDATA "Programs\Microsoft VS Code\Code.exe"
    $p = Start-Process -FilePath $code -ArgumentList "--user-data-dir", "`"$prof`"", "--extensions-dir", "`"$prof-ext`"", "--disable-workspace-trust", "--new-window", "`"$file`"" -PassThru
    $started += $p
    $target = Wait-Window {
      Get-CimInstance Win32_Process -Filter "Name='Code.exe'" | Where-Object { $_.CommandLine -like "*glance-drive*" } |
        ForEach-Object { [D]::Windows([uint32]$_.ProcessId) } | Where-Object { [D]::Title($_) -like "*notes.txt*" } | Select-Object -First 1
    } 40000
    Start-Sleep -Milliseconds 2500
  } elseif ($Phase -eq "terminal") {
    $file = Join-Path $tmp "terminal.txt"
    $words | Set-Content -Encoding ASCII $file
    $before = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue | ForEach-Object { [D]::Windows([uint32]$_.Id) })
    Start-Process -FilePath "wt.exe" -ArgumentList "-w", "new", "--title", "GlanceTerminalTest", "cmd", "/k", "type `"$file`""
    $target = Wait-Window {
      Get-Process WindowsTerminal -ErrorAction SilentlyContinue | ForEach-Object { [D]::Windows([uint32]$_.Id) } |
        Where-Object { $before -notcontains $_ -and [D]::Title($_) -like "*GlanceTerminalTest*" } | Select-Object -First 1
    }
    Start-Sleep -Milliseconds 1500
  }
  Log "window $([D]::Cls($target)) '$([D]::Title($target))'"
  if (-not [D]::Front($target)) { Start-Sleep -Milliseconds 300; [void][D]::Front($target) }
  Start-Sleep -Milliseconds 300
  if ([D]::GetForegroundWindow() -ne $target) { throw "could not bring the test window to the front" }
  # the words selected
  if ($Phase -eq "vscode") {
    Key-To $target ([byte[]](0x11, 0x41))
    Start-Sleep -Milliseconds 300
  } elseif ($Phase -eq "terminal") {
    # (the terminal's own text control, of the window's controls with text: the one showing the words; its first row on
    # the screen selected through UI Automation, as Windows Terminal lets a reader select)
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($target)
    $cond = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::IsTextPatternAvailableProperty), $true
    $tp = $null
    foreach ($el in $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)) {
      $p = $el.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
      if ($p.DocumentRange.GetText(4000) -like "*Terminals expose*") { $tp = $p; Log "terminal text control: $($el.Current.ClassName)"; break }
    }
    if (-not $tp) { throw "no text control with the words in the terminal" }
    $vis = $tp.GetVisibleRanges()
    $first = if ($vis.Length -gt 0) { $vis[0].Clone() } else { $tp.DocumentRange.Clone() }
    $first.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End, $first, [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start)
    $first.ExpandToEnclosingUnit([System.Windows.Automation.Text.TextUnit]::Line)
    Log "terminal first row: '$($first.GetText(200).Trim())'"
    $first.Select()
    Start-Sleep -Milliseconds 300
    $tsel = $tp.GetSelection()
    if ($tsel.Length -gt 0) {
      Log "terminal selection: $($tsel[0].GetText(-1).Trim().Length) chars"
      $termRects = $tsel[0].GetBoundingRectangles()
    }
  }
  $rects = if ($termRects) { $termRects } else { Selection-Rect }
  if ($rects) {
    $last = $rects[$rects.Length - 1]
    [void][D]::SetCursorPos([int]($last.Right - 6), [int]($last.Top + $last.Height / 2))
    Log ("selection rect {0}" -f (($rects | ForEach-Object { "$([int]$_.Left),$([int]$_.Top) $([int]$_.Width)x$([int]$_.Height)" }) -join '; '))
  } else {
    $r = New-Object D+RECT; [void][D]::GetWindowRect($target, [ref]$r)
    [void][D]::SetCursorPos([int](($r.Left + $r.Right) / 2), [int]($r.Top + 260))
    Log "no selection rectangle from UIA: pointer put in the window"
  }
  Start-Sleep -Milliseconds 200
  $clipBefore = Clip-Print
  if ($Phase -in "stream", "rich", "long") {
    $cp = New-Object D+POINT; [void][D]::GetCursorPos([ref]$cp)
    $fr = New-Object D+RECT; $fr.Left = $cp.X - 120; $fr.Top = $cp.Y - 20; $fr.Right = $cp.X + 760; $fr.Bottom = $cp.Y + 520
    if ($Phase -in "rich", "long") {
      # (a tall card, maybe put over the pointer: room above and below it, inside the screens)
      $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
      $fr.Left = [Math]::Max($vs.Left, $cp.X - 200); $fr.Top = [Math]::Max($vs.Top, $cp.Y - 760)
      $fr.Right = [Math]::Min($vs.Right, $cp.X + 760); $fr.Bottom = [Math]::Min($vs.Bottom, $cp.Y + 760)
    }
    Film $Phase $fr $FilmMs { Press-Hotkey $target }
    if ([D]::GetForegroundWindow() -eq $target) { [D]::Key(0x1B, $false); [D]::Key(0x1B, $true) }
    return
  }
  if ($Phase -eq "film") {
    # (where the card will come: below the pointer, as wide as its window can be; filmed from the press of the keys)
    $cp = New-Object D+POINT; [void][D]::GetCursorPos([ref]$cp)
    $fr = New-Object D+RECT; $fr.Left = $cp.X - 120; $fr.Top = $cp.Y - 20; $fr.Right = $cp.X + 760; $fr.Bottom = $cp.Y + 480
    Film "in" $fr 900 { Press-Hotkey $target }
    Start-Sleep -Milliseconds 300
    if ([D]::GetForegroundWindow() -eq $target) { Film "out" $fr 400 { [D]::Key(0x1B, $false); [D]::Key(0x1B, $true) } }
    return
  }
  Press-Hotkey $target
  try { $pop = Wait-Window { Glance-Popup } 8000 } catch { Glance-Popup -Say; throw }
  Start-Sleep -Milliseconds 700
  $pop = Glance-Popup
  $pr = $pop.r
  Log "popup at $($pr.Left),$($pr.Top) $($pr.Right - $pr.Left)x$($pr.Bottom - $pr.Top); front still: $([D]::Cls([D]::GetForegroundWindow()))"
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $full = New-Object D+RECT; $full.Left = $vs.Left; $full.Top = $vs.Top; $full.Right = $vs.Right; $full.Bottom = $vs.Bottom
  $tr = New-Object D+RECT; [void][D]::GetWindowRect($target, [ref]$tr)
  # (the close-up: the words selected and the popup, with room round them)
  $sl = $pr.Left; $st = $pr.Top; $sr = $pr.Right
  if ($rects) { foreach ($q in $rects) { $sl = [Math]::Min($sl, [int]$q.Left); $st = [Math]::Min($st, [int]$q.Top); $sr = [Math]::Max($sr, [int]$q.Right) } }
  $c = New-Object D+RECT
  $c.Left = [Math]::Max($full.Left, $sl - 90)
  $c.Top = [Math]::Max($full.Top, $st - 90)
  $c.Right = [Math]::Min($full.Right, $sr + 90)
  $c.Bottom = [Math]::Min($full.Bottom, $pr.Bottom + 90)
  Shot "$Phase-closeup.png" $c
  Shot "$Phase-fullscreen.png" $full
  Shot "$Phase-popup.png" $pr
  $clipAfter = Clip-Print
  Log "clipboard $(if ($clipBefore -eq $clipAfter) { 'as it was' } else { 'CHANGED' }): $clipAfter"
  if ($Phase -eq "chrome") {
    # dragged by its card (its first line of words, not its button): it follows the pointer, the program keeps the keyboard
    $k = 1.5
    $sx = [int]($pr.Left + 60); $sy = [int]($pr.Top + 30)
    [D]::Drag($sx, $sy, $sx + 300, $sy + 80)
    Start-Sleep -Milliseconds 300
    $moved = Glance-Popup
    if ($moved) {
      Log ("after a drag of 300,80 the popup is at {0},{1} (from {2},{3}); front: {4}" -f $moved.r.Left, $moved.r.Top, $pr.Left, $pr.Top, [D]::Cls([D]::GetForegroundWindow()))
      Shot "$Phase-dragged.png" $full
    } else { Log "after the drag the popup is gone" }
  }
  # Escape closes it (pressed only in the test window; else the popup is closed by a message)
  if ([D]::GetForegroundWindow() -eq $target) {
    [D]::Key(0x1B, $false); [D]::Key(0x1B, $true)
    Start-Sleep -Milliseconds 500
    Log "after Escape the popup is $(if (Glance-Popup) { 'still shown' } else { 'gone' }); front: $([D]::Cls([D]::GetForegroundWindow()))"
  } else {
    [void][D]::PostMessage($pop.h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
    Log "the test window is not in front: popup closed by WM_CLOSE"
  }
  if ($Phase -eq "chrome") {
    # a click outside it closes it too: the shortcut again, then a click on the page's empty part, in the test window
    Press-Hotkey $target
    try { $pop = Wait-Window { Glance-Popup } 8000 } catch { Glance-Popup -Say; throw }
    Start-Sleep -Milliseconds 300
    $wr = New-Object D+RECT; [void][D]::GetWindowRect($target, [ref]$wr)
    $cx = [int]($wr.Right - 200); $cy = [int]($wr.Bottom - 150)
    if ([D]::GetForegroundWindow() -ne $target) { throw "not in front before the click" }
    [void][D]::SetCursorPos($cx, $cy); Start-Sleep -Milliseconds 80
    [D]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); [D]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 500
    Log "after a click outside at $cx,$cy the popup is $(if (Glance-Popup) { 'still shown' } else { 'gone' }); front: $([D]::Cls([D]::GetForegroundWindow()))"
  }
} finally {
  if ($target) { [void][D]::PostMessage($target, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
  Start-Sleep -Milliseconds 800
  if ($Phase -ne "terminal") {
    Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*glance-drive*" -and ($_.Name -eq 'chrome.exe' -or $_.Name -eq 'Code.exe') } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  }
  if (Test-Path $appLog) {
    $fs = [IO.File]::Open($appLog, 'Open', 'Read', 'ReadWrite'); $null = $fs.Seek($logAt, 'Begin')
    "--- glance.log"
    (New-Object IO.StreamReader($fs)).ReadToEnd()
    $fs.Close()
  }
}
