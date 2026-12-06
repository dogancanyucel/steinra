# Draws the installer wizard's two pictures from Steinra's own icon (owner 2026-12-06: Inno Setup's stock box-and-disc
# art stood where Steinra's mark belongs), at 100 %, 150 % and 200 % so Inno picks the one for the screen's scale:
# - the welcome and finish pages' left panel: the Windows app's ROG ground (RogKit `Rog.ground` 0B0B0E), a red-orange
#   accent line (`Rog.accent` FF3D1F) and the icon;
# - the other pages' top-right corner: the icon on the header's white.
# Written into the installer's staging folder by make-installer.ps1 (never committed: drawn from Resources\AppIcon.ico,
# the one source of the icon). Bitmaps, the format every Inno Setup 6 reads.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\make-wizard-images.ps1 -Out <folder>
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$ico = Join-Path $repo 'Resources\AppIcon.ico'
New-Item -ItemType Directory -Force $Out | Out-Null
# The icon's largest image, read from the .ico's own directory: its 256 px entry is PNG data, which
# System.Drawing.Icon.ToBitmap turned into coloured noise (seen on the first draft, 2026-12-06).
$bytes = [IO.File]::ReadAllBytes($ico)
$count = [BitConverter]::ToUInt16($bytes, 4)
$best = $null
for ($i = 0; $i -lt $count; $i++) {
    $e = 6 + 16 * $i
    $side = if ($bytes[$e] -eq 0) { 256 } else { [int]$bytes[$e] }
    $entry = @{ side = $side; size = [BitConverter]::ToUInt32($bytes, $e + 8); offset = [BitConverter]::ToUInt32($bytes, $e + 12) }
    if ($null -eq $best -or $entry.side -gt $best.side) { $best = $entry }
}
$data = New-Object byte[] $best.size
[Array]::Copy($bytes, $best.offset, $data, 0, $best.size)
if (-not ($data[0] -eq 0x89 -and $data[1] -eq 0x50 -and $data[2] -eq 0x4E -and $data[3] -eq 0x47)) {
    throw "AppIcon.ico's $($best.side) px image is not PNG data: draw it with make-icon.swift on the Mac"
}
$icon = [System.Drawing.Image]::FromStream((New-Object IO.MemoryStream(, $data)))
"icon: $($best.side) px, $($icon.Width) x $($icon.Height)"

function Save-Picture([int]$w, [int]$h, [string]$name, [scriptblock]$draw) {
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    & $draw $g $w $h
    $g.Dispose()
    $path = Join-Path $Out $name
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Bmp)
    $bmp.Dispose()
    $path
}

foreach ($scale in 100, 150, 200) {
    $k = $scale / 100
    Save-Picture ([int](164 * $k)) ([int](314 * $k)) "wizard-large-$scale.bmp" {
        param($g, $w, $h)
        $g.Clear([System.Drawing.Color]::FromArgb(0x0B, 0x0B, 0x0E))
        $accent = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0xFF, 0x3D, 0x1F))
        $g.FillRectangle($accent, 0, 0, $w, [int][Math]::Max(3, 4 * $k))
        $side = [int]($w * 0.62)
        $g.DrawImage($icon, [int](($w - $side) / 2), [int]($h * 0.30), $side, $side)
    } | Out-Null
    Save-Picture ([int](55 * $k)) ([int](55 * $k)) "wizard-small-$scale.bmp" {
        param($g, $w, $h)
        $g.Clear([System.Drawing.Color]::White)
        $g.DrawImage($icon, 0, 0, $w, $h)
    } | Out-Null
}
Get-ChildItem $Out -Filter 'wizard-*.bmp' | ForEach-Object { "$($_.Name) $($_.Length) bytes" }
