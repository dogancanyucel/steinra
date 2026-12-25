# Copies one Steinra window's real pixels to a PNG (LESSONS 2026-11-22: CopyFromScreen after SetProcessDPIAware, the
# window brought to the front first; computer-use's screenshot is scaled). Optionally scrolls the page first with
# WM_MOUSEWHEEL notches, so a row below the fold can be judged too. Run outside the agent's sandbox.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\shot.ps1 -Out build\shots\page.png
#        [-Class SteinraMain] [-ProcessId <pid>] [-Scroll <notches down>] [-Scale 0.5]
# -ProcessId: that process's window of the class, as a measuring copy beside the owner's Steinra has the same
# classes (F4, 2026-12-20); without it the first window of the class, which may be his.
# A window that another one covers, or that reaches past the screen, is asked for its own pixels (PrintWindow) and the line says so: Windows lets no
# program of the background take the front, and four pictures of pages showed the windows over them (2026-12-24). The strip's and the preview's glass is
# not in such a picture.
param([Parameter(Mandatory = $true)][string]$Out, [string]$Class = 'SteinraMain', [int]$ProcessId = 0, [int]$Scroll = 0,
      [double]$Scale = 1.0)
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SteinraShot {
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string windowClass, string title);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
  public delegate bool EnumProc(IntPtr window, IntPtr data);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr data);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassNameW(IntPtr window, System.Text.StringBuilder name, int size);
  [StructLayout(LayoutKind.Sequential)] public struct Pt { public int X, Y; }
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Pt point);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window, uint flags);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
  [DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr window, int index);
  // A window laid out from right to left (WS_EX_LAYOUTRTL) hands its own pixels over as in a mirror, letters too.
  public static bool Mirrored(IntPtr window) { return (GetWindowLongW(window, -20) & 0x400000) != 0; }
  // What lies over the window at 9 by 9 points of it: a window's class, or the screen's edge; null when all of it is in sight.
  public static string Over(IntPtr window, Rect r) {
    for (int i = 1; i < 18; i += 2) for (int k = 1; k < 18; k += 2) {
      var p = new Pt { X = r.Left + (r.Right - r.Left) * i / 18, Y = r.Top + (r.Bottom - r.Top) * k / 18 };
      IntPtr there = GetAncestor(WindowFromPoint(p), 2);
      if (there == window) continue;
      if (there == IntPtr.Zero) return "the screen's edge";
      var name = new System.Text.StringBuilder(256); GetClassNameW(there, name, name.Capacity); return name.ToString();
    }
    return null;
  }
  public static IntPtr FindOwn(string windowClass, uint process) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((window, data) => {
      uint owner; GetWindowThreadProcessId(window, out owner);
      if (owner != process) return true;
      var name = new System.Text.StringBuilder(256); GetClassNameW(window, name, name.Capacity);
      if (name.ToString() != windowClass) return true;
      found = window; return false;
    }, IntPtr.Zero);
    return found;
  }
}
'@
[SteinraShot]::SetProcessDPIAware() | Out-Null
$window = if ($ProcessId) { [SteinraShot]::FindOwn($Class, $ProcessId) } else { [SteinraShot]::FindWindowW($Class, [NullString]::Value) }
if ($window -eq [IntPtr]::Zero) { "no $Class window (inside a sandbox, or Steinra not open)"; exit 1 }
# A minimized window reports a 160x28 rectangle off screen (T97, 2026-12-05: the shot came back 160x28): restore it first.
if ([SteinraShot]::IsIconic($window)) { [SteinraShot]::ShowWindow($window, 9) | Out-Null; Start-Sleep -Milliseconds 400 }
[SteinraShot]::SetForegroundWindow($window) | Out-Null
$rect = New-Object SteinraShot+Rect
[SteinraShot]::GetWindowRect($window, [ref]$rect) | Out-Null
for ($i = 0; $i -lt $Scroll; $i++) {
    # WM_MOUSEWHEEL, one notch down (-120 in the high word), the pointer's place in lParam: the window's middle.
    $x = [int](($rect.Left + $rect.Right) / 2); $y = [int](($rect.Top + $rect.Bottom) / 2)
    $w = [IntPtr]([int64](-120 -shl 16) -band 0xFFFFFFFF)
    [SteinraShot]::SendMessageW($window, 0x020A, $w, [IntPtr](($y -shl 16) -bor ($x -band 0xFFFF))) | Out-Null
}
Start-Sleep -Milliseconds 400
$width = $rect.Right - $rect.Left; $height = $rect.Bottom - $rect.Top
$bitmap = New-Object System.Drawing.Bitmap $width, $height
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
$over = [SteinraShot]::Over($window, $rect)
if ($over) {
    $dc = $graphics.GetHdc()
    [SteinraShot]::PrintWindow($window, $dc, 2) | Out-Null
    $graphics.ReleaseHdc($dc)
    if ([SteinraShot]::Mirrored($window)) { $bitmap.RotateFlip([System.Drawing.RotateFlipType]::RotateNoneFlipX) }
} else { $graphics.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bitmap.Size) }
if ($Scale -ne 1.0) {
    $small = New-Object System.Drawing.Bitmap ([int]($width * $Scale)), ([int]($height * $Scale))
    $g = [System.Drawing.Graphics]::FromImage($small)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.DrawImage($bitmap, 0, 0, $small.Width, $small.Height)
    $bitmap = $small
}
New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
$bitmap.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
"$Out ${width}x${height}" + $(if ($over) { " (its own pixels: under $over)" })
