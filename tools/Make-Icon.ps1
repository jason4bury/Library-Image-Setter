<#
.SYNOPSIS
    Draws Library Image Setter's icon: a white picture with hills and a sun, on a solid cobalt tile.

.DESCRIPTION
    Writes assets\Library-Image-Setter.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own
    size so the small ones stay sharp) and assets\Library-Image-Setter.png (256 pixels, for the README and
    About box). The tile fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are
    stored as plain bitmaps, not PNG: Windows' taskbar can show small PNG entries blank or washed out.

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#0047AB'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#0047AB',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing
$base = 'Library-Image-Setter'

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    if ($R -le 0.5) { $p.AddRectangle((New-Object Drawing.RectangleF $X, $Y, $W, $H)); return $p }
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $c = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $c.R + 34), [Math]::Min(255, $c.G + 34), [Math]::Min(255, $c.B + 34))
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.16 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $c, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # The picture: a white card with a landscape (two hills and a sun) cut into it in the tile's colour.
    $m = if ($small) { [Math]::Max(2.0, [Math]::Round($s * 0.14)) } else { $s * 0.16 }
    $cw = $s - 2 * $m; $ch = if ($small) { [Math]::Round($cw * 0.8) } else { $cw * 0.78 }
    $cx = $m; $cy = if ($small) { [Math]::Round(($s - $ch) / 2) } else { ($s - $ch) / 2 }
    $g.FillPath([Drawing.Brushes]::White, (New-RoundRect ([single]$cx) ([single]$cy) ([single]$cw) ([single]$ch) ([single]([Math]::Max(1.0, $s * 0.05)))))
    $ink = New-Object Drawing.SolidBrush $c
    $pad = if ($small) { [Math]::Max(1.0, [Math]::Round($s * 0.07)) } else { $s * 0.06 }
    $ix = $cx + $pad; $iy = $cy + $pad; $iw = $cw - 2 * $pad; $ih = $ch - 2 * $pad
    $base = $iy + $ih
    $hill1 = [Drawing.PointF[]]@(
        (New-Object Drawing.PointF ([single]$ix), ([single]$base)),
        (New-Object Drawing.PointF ([single]($ix + $iw * 0.36)), ([single]($iy + $ih * 0.30))),
        (New-Object Drawing.PointF ([single]($ix + $iw * 0.72)), ([single]$base)))
    $hill2 = [Drawing.PointF[]]@(
        (New-Object Drawing.PointF ([single]($ix + $iw * 0.42)), ([single]$base)),
        (New-Object Drawing.PointF ([single]($ix + $iw * 0.72)), ([single]($iy + $ih * 0.52))),
        (New-Object Drawing.PointF ([single]($ix + $iw)), ([single]$base)))
    $g.FillPolygon($ink, $hill1); $g.FillPolygon($ink, $hill2)
    if ($Size -ge 20) {
        $sun = [Math]::Max(2.0, $ih * 0.26)
        $g.FillEllipse($ink, [single]($ix + $iw * 0.70), [single]($iy + $ih * 0.04), [single]$sun, [single]$sun)
    }
    $g.Dispose()
    return $bmp
}
function Get-IconEntryBytes([Drawing.Bitmap]$Bmp, [int]$Size) {
    if ($Size -gt 64) {
        $ms = New-Object IO.MemoryStream
        $Bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        return , $ms.ToArray()
    }
    # A plain 32-bit bitmap (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask).
    $rect = New-Object Drawing.Rectangle 0, 0, $Size, $Size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $Size * 4
    $px = New-Object byte[] ($stride * $Size)
    for ($y = 0; $y -lt $Size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([math]::Ceiling($Size / 32.0) * 4) * $Size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$Size); $w.Write([int32]($Size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $Size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) { $img.Save((Join-Path $OutDir "$base.png"), [Drawing.Imaging.ImageFormat]::Png) }
    , (Get-IconEntryBytes $img $sz)
    $img.Dispose()
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $entries[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($e in $entries) { $bw.Write([byte[]]$e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir "$base.ico"), $out.ToArray())
Write-Output "$base.ico ($($sizes -join ', ') px) and $base.png in $OutDir, colour $Colour"


