# T63 (0bc00aa): a click-through, see-through full-screen topmost layer (the shape of the computer-use frame, ex
# 0x08280028, which Windows reports to AppBars as a full-screen program) for 4 s; prints the strip's visibility and
# topmost flag before, while it is up and after it is gone. Holds: visible all three times, topmost False only while up.
# Usage: powershell -NoProfile -STA -ExecutionPolicy Bypass -File scripts\windows\overlay-probe.ps1
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System; using System.Runtime.InteropServices; using System.Windows.Forms; using System.Drawing;
public class Layer : Form {
  public Layer() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; TopMost = true; Opacity = 0.02;
    StartPosition = FormStartPosition.Manual; Bounds = Screen.PrimaryScreen.Bounds; BackColor = Color.Black; }
  protected override bool ShowWithoutActivation { get { return true; } }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x00080000 | 0x20 | 0x8; return p; } }
}
public static class S {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public static string Strip() { var h = FindWindowW("SteinraStrip", null);
    return "strip visible=" + IsWindowVisible(h) + " topmost=" + ((GetWindowLong(h, -20) & 8) != 0); }
}
'@
[S]::SetProcessDPIAware() | Out-Null
"before:      " + [S]::Strip()
$layer = New-Object Layer
$layer.Show()
$t = [Diagnostics.Stopwatch]::StartNew(); while ($t.ElapsedMilliseconds -lt 4000) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
"layer up:    " + [S]::Strip()
$layer.Close(); $layer.Dispose()
$t.Restart(); while ($t.ElapsedMilliseconds -lt 4000) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
"layer gone:  " + [S]::Strip()
