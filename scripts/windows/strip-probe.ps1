# T63: the strip's place in physical pixels against the screen and the work area Windows leaves for other windows.
# Holds: strip at the top edge, full width, its bottom == the work area's top (windows open below it).
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Probe63 {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, out RECT r, uint d);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
}
'@
[void][Probe63]::SetProcessDpiAwarenessContext([IntPtr]-4)   # per-monitor v2: physical pixels
$w = [Probe63]::FindWindowW('SteinraStrip', [NullString]::Value)
if ($w -eq [IntPtr]::Zero) { 'no strip'; exit 1 }
$r = New-Object Probe63+RECT; [void][Probe63]::GetWindowRect($w, [ref]$r)
$wa = New-Object Probe63+RECT; [void][Probe63]::SystemParametersInfo(0x30, 0, [ref]$wa, 0)
$sw = [Probe63]::GetSystemMetrics(0); $sh = [Probe63]::GetSystemMetrics(1)
# A side taskbar trims the strip's ends: it spans the work area's width, not the screen's.
$ok = ($r.T -eq 0) -and ($r.L -eq $wa.L) -and ($r.R -eq $wa.R) -and ($wa.T -eq $r.B)
$pv = [Probe63]::FindWindowW('SteinraPreview', [NullString]::Value)
# The preview window exists hidden between openings with its last place: only an open one is judged (2026-12-05).
if ($pv -ne [IntPtr]::Zero -and [Probe63]::IsWindowVisible($pv)) {
  $q = New-Object Probe63+RECT; [void][Probe63]::GetWindowRect($pv, [ref]$q)
  # The preview opens under the strip, inside the screen, its right end near the label's (the label sits at the right).
  $pok = ($q.T -ge $r.B) -and ($q.T -le $r.B + 16) -and ($q.R -le $sw) -and ($q.L -ge $wa.L) -and ($q.B -le $sh)
  "preview $($q.L),$($q.T)-$($q.R),$($q.B) $($q.R - $q.L)x$($q.B - $q.T) -> $(if ($pok) {'HOLDS'} else {'BROKEN'})"
}
"strip $($r.L),$($r.T)-$($r.R),$($r.B) h=$($r.B - $r.T) dpi=$([Probe63]::GetDpiForWindow($w)) screen=${sw}x${sh} workarea $($wa.L),$($wa.T)-$($wa.R),$($wa.B) -> $(if ($ok) {'HOLDS'} else {'BROKEN'})"
