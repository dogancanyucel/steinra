# The strip's label over several desktop photos without changing the owner's (T219): a borderless window lies along the top edge showing each
# photo's top rows, a measuring copy of Steinra stands above it, and the right end of the strip is copied from the screen, three times its
# size, one row for each photo. About 4 s a photo; the last row is his own desktop. Ends its copy by pid. Run outside the agent's sandbox.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\strip-photos.ps1 -Out build\strip.png [-Exe <Steinra.exe>] [-Photos a.jpg,b.jpg]
param([Parameter(Mandatory = $true)][string]$Out, [string]$Exe = '', [string[]]$Photos = @(), [int]$Width = 640)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if (-not $Exe) { $Exe = Join-Path $repo '.build\out\Products\Release-windows-x86_64\Steinra.exe' }
if ($Photos.Count -eq 0) { $Photos = 'ThemeA\img21.jpg', 'ThemeB\img25.jpg', 'ThemeC\img29.jpg', 'Spotlight\img50.jpg' | ForEach-Object { Join-Path "$env:WINDIR\Web\Wallpaper" $_ } }
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Runtime.InteropServices; using System.Windows.Forms;
public class PhotoBand : Form {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  protected override bool ShowWithoutActivation { get { return true; } }
  // A tool window that takes no click and no focus, above his windows for the few seconds it stands.
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80 | 0x20 | 0x8; return p; } }
}
'@
[void][PhotoBand]::SetProcessDPIAware()
$area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
$height = $area.Top - $screen.Top
if ($height -lt 10) { 'no strip along the top'; exit 1 }
function Wait-Shown([double]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 30 }
}
$band = New-Object PhotoBand
$band.FormBorderStyle = 'None'; $band.StartPosition = 'Manual'; $band.ShowInTaskbar = $false
$band.Bounds = New-Object Drawing.Rectangle $area.Left, $screen.Top, $area.Width, $height
$rows = New-Object Drawing.Bitmap ($Width * 3), (($height * 3 + 9) * ($Photos.Count + 1))
$to = [Drawing.Graphics]::FromImage($rows)
$to.InterpolationMode = 'NearestNeighbor'; $to.PixelOffsetMode = 'Half'
$copy = $null
try {
    $band.Show()
    Wait-Shown 0.3
    $copy = Start-Process $Exe -ArgumentList '--measuring-copy', '--background' -PassThru
    Wait-Shown 4
    for ($n = 0; $n -le $Photos.Count; $n++) {
        if ($n -lt $Photos.Count) {
            $photo = [Drawing.Image]::FromFile($Photos[$n])
            $scale = [Math]::Max($screen.Width / $photo.Width, $screen.Height / $photo.Height)
            $slice = New-Object Drawing.Bitmap $area.Width, $height
            $g = [Drawing.Graphics]::FromImage($slice)
            $g.InterpolationMode = 'HighQualityBicubic'
            $g.DrawImage($photo, [single](($screen.Width - $photo.Width * $scale) / 2 - $area.Left), [single](($screen.Height - $photo.Height * $scale) / 2), [single]($photo.Width * $scale), [single]($photo.Height * $scale))
            $g.Dispose(); $photo.Dispose()
            $band.BackgroundImage = $slice
        } else { $band.Hide() }
        # Two looks of the strip, 2 s apart: the first may have read the photo before.
        Wait-Shown 4.5
        $shot = New-Object Drawing.Bitmap $Width, $height
        $s = [Drawing.Graphics]::FromImage($shot)
        $s.CopyFromScreen($area.Right - $Width, $screen.Top, 0, 0, $shot.Size)
        $s.Dispose()
        $to.DrawImage($shot, 0, $n * ($height * 3 + 9), $Width * 3, $height * 3)
        $shot.Dispose()
    }
    $path = if ([IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path (Get-Location) $Out }
    $rows.Save($path)
    "$path $($rows.Width)x$($rows.Height), copy pid $($copy.Id)"
} finally {
    if ($copy -and -not $copy.HasExited) { Stop-Process -Id $copy.Id -Force }
    $band.Close()
}
