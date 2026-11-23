# assets\glance.ico drawn here (no image editor, no assets of anyone else's): a dark rounded square with a white U+8BD1 (yi, "translate"), each
# size drawn at that size (16 to 256 pixels, PNGs inside the ICO) so the notification area's 16-24 px stay crisp.
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..").Path
Add-Type -AssemblyName System.Drawing
$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
function Rounded([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  $d = 2 * $r
  $p.AddArc($x, $y, $d, $d, 180, 90)
  $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
  $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
  $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
  $p.CloseFigure()
  $p
}
$pngs = foreach ($n in $sizes) {
  $b = New-Object System.Drawing.Bitmap $n, $n
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
  $g.Clear([System.Drawing.Color]::Transparent)
  $inset = [Math]::Max(0.5, $n * 0.03)
  $path = Rounded $inset $inset ($n - 2 * $inset) ($n - 2 * $inset) ($n * 0.22)
  $top = [System.Drawing.Color]::FromArgb(255, 0x34, 0x38, 0x42)
  $bottom = [System.Drawing.Color]::FromArgb(255, 0x17, 0x19, 0x1E)
  $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush ([System.Drawing.PointF]::new(0, 0)), ([System.Drawing.PointF]::new(0, $n)), $top, $bottom
  $g.FillPath($brush, $path)
  if ($n -ge 32) {
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(40, 255, 255, 255)), ([float]([Math]::Max(1, $n / 64)))
    $g.DrawPath($pen, $path)
  }
  $font = New-Object System.Drawing.Font "Microsoft YaHei UI", ([float]($n * 0.56)), ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
  $fmt = New-Object System.Drawing.StringFormat
  $fmt.Alignment = [System.Drawing.StringAlignment]::Center
  $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
  $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 0xF3, 0xF5, 0xF8))
  $g.DrawString([string][char]0x8BD1, $font, $white, (New-Object System.Drawing.RectangleF 0, ($n * 0.03), $n, $n), $fmt)
  # (an accent under the glyph: the translation's line)
  if ($n -ge 24) {
    $accent = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 0x6E, 0xA8, 0xFF))
    $g.FillRectangle($accent, [float]($n * 0.30), [float]($n * 0.80), [float]($n * 0.40), [float]([Math]::Max(1, $n * 0.05)))
  }
  $ms = New-Object IO.MemoryStream
  $b.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $b.Dispose()
  , $ms.ToArray()
}
$out = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $out
$w.Write([UInt16]0); $w.Write([UInt16]1); $w.Write([UInt16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $n = $sizes[$i]
  $w.Write([byte]($(if ($n -ge 256) { 0 } else { $n }))); $w.Write([byte]($(if ($n -ge 256) { 0 } else { $n })))
  $w.Write([byte]0); $w.Write([byte]0); $w.Write([UInt16]1); $w.Write([UInt16]32)
  $w.Write([UInt32]$pngs[$i].Length); $w.Write([UInt32]$offset)
  $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $w.Write($p) }
[IO.File]::WriteAllBytes("$repo\assets\glance.ico", $out.ToArray())
[IO.File]::WriteAllBytes("$repo\assets\icon-256.png", $pngs[-1])
"assets\glance.ico: $($sizes -join ', ')"
