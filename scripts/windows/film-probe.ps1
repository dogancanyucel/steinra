# T223, D4: what the strip's glass looks like once a full-screen program has gone. A plain window over the whole main screen for a few seconds (it says what it is), then
# the colour of the strip's dock is read off the screen every 100 ms. HOLDS: from the second look on the dock has the colour it had before; BROKEN: it stands in the
# film's colour until the strip's next look, up to 2 s. Then a click-through layer (as overlay-probe.ps1's): the strip must stay in sight under it.
# NOT JUDGED (exit 2) when the film never covered the strip: Windows lets no program of the background take the front (its lock stands at 2,147,483,647 ms on this
# laptop), so the film borrows the front window's input for the call. The dock is read above and under its gauges: a spot at its end was the memory's red dot, and
# the first run said HOLDS of a strip nothing had covered (2026-12-24).
# -Control, the probe's own red check: the film stays under the strip, whose glass takes its colour and keeps it for a moment after: it must say BROKEN.
# Usage: powershell -NoProfile -STA -ExecutionPolicy Bypass -File scripts\windows\film-probe.ps1 [-Seconds 5] [-Control]
param([int]$Seconds = 5, [switch]$Control)
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System; using System.Runtime.InteropServices; using System.Windows.Forms; using System.Drawing;
public class Film : Form {
  public bool Quiet;
  protected override bool ShowWithoutActivation { get { return Quiet; } }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; if (Quiet) p.ExStyle |= 0x08000000; return p; } }
  public Film() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; Bounds = Screen.PrimaryScreen.Bounds; BackColor = Color.FromArgb(170, 60, 20);
    var l = new Label(); l.Text = "Steinra: a few seconds' test"; l.ForeColor = Color.White; l.Font = new Font("Segoe UI", 24); l.AutoSize = true; l.Location = new Point(80, 200); Controls.Add(l); }
}
public class Veil : Form {
  public Veil() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; TopMost = true; Opacity = 0.02; StartPosition = FormStartPosition.Manual; Bounds = Screen.PrimaryScreen.Bounds; BackColor = Color.Black; }
  protected override bool ShowWithoutActivation { get { return true; } }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x00080000 | 0x20 | 0x8; return p; } }
}
public static class Dock {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int l, t, r, b; }
  [StructLayout(LayoutKind.Sequential)] public struct P { public int x, y; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string c, IntPtr t);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(P p);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint f);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  static IntPtr Strip() { return FindWindowW("SteinraStrip", IntPtr.Zero); }
  // The label's own button is the strip's one child: its left end is the dock's rounded end, 6 px in is glass without a word on it.
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr w);
  [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr w);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, IntPtr p);
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool on);
  // Puts a window in front and returns the one that was.
  public static IntPtr Front(IntPtr w) {
    IntPtr was = GetForegroundWindow(); uint its = GetWindowThreadProcessId(was, IntPtr.Zero), mine = GetCurrentThreadId();
    AttachThreadInput(mine, its, true); BringWindowToTop(w); SetForegroundWindow(w); AttachThreadInput(mine, its, false);
    return was;
  }
  static R Label() { R r; GetWindowRect(GetWindow(Strip(), 5), out r); return r; }
  public static Color Glass() {
    var r = Label(); int h = r.b - r.t, wide = r.r - r.l - 2 * h, red = 0, green = 0, blue = 0, n = 0;
    using (var b = new Bitmap(wide, h)) { using (var g = Graphics.FromImage(b)) g.CopyFromScreen(r.l + h, r.t, 0, 0, b.Size);
      foreach (int y in new[] { 2, h - 3 }) for (int x = 0; x < wide; x += 2) { var c = b.GetPixel(x, y); red += c.R; green += c.G; blue += c.B; n++; } }
    return Color.FromArgb(red / n, green / n, blue / n);
  }
  public static bool InSight() { var r = Label(); var w = WindowFromPoint(new P { x = (r.l + r.r) / 2, y = (r.t + r.b) / 2 }); return GetAncestor(w, 2) == Strip(); }
}
'@
[void][Dock]::SetThreadDpiAwarenessContext([IntPtr](-4))
function Off($a, $b) { [Math]::Max([Math]::Max([Math]::Abs($a.R - $b.R), [Math]::Abs($a.G - $b.G)), [Math]::Abs($a.B - $b.B)) }
function Pass([int]$ms) { $t = [Diagnostics.Stopwatch]::StartNew(); while ($t.ElapsedMilliseconds -lt $ms) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 } }
$before = [Dock]::Glass()
"before: $($before.R),$($before.G),$($before.B) in sight: $([Dock]::InSight())"
$film = New-Object Film -Property @{ Quiet = $Control.IsPresent }
$film.Show(); $was = if ($Control) { [IntPtr]::Zero } else { [Dock]::Front($film.Handle) }
Pass ($Seconds * 1000)
$over = -not [Dock]::InSight(); $filmed = [Dock]::Glass()
"film up: $($filmed.R),$($filmed.G),$($filmed.B) read at the dock's place, off by $(Off $filmed $before); the strip in sight: $(-not $over)"
$film.Close(); $film.Dispose()
$late = 0
for ($n = 0; $n -lt 30; $n++) {
    Pass 100
    $now = [Dock]::Glass(); $off = Off $now $before
    if ($n -ge 1 -and $off -gt 24) { $late = ($n + 1) * 100 }
    if ($n -lt 3 -or $n % 5 -eq 0) { "after $(($n + 1) * 100) ms: $($now.R),$($now.G),$($now.B) off by $off" }
}
if (-not $Control) { [void][Dock]::Front($was) }
if (-not $Control -and -not $over -or (Off $filmed $before) -le 24) { 'NOT JUDGED: the film did not cover the strip, or its colour is too near to the dock''s own'; exit 2 }
$veil = New-Object Veil
$veil.Show(); Pass 3000
$seen = [Dock]::InSight()
$veil.Close(); $veil.Dispose()
"under a click-through layer: in sight: $seen"
if ($late -eq 0 -and $seen) { 'HOLDS'; exit 0 }
"BROKEN: the film's colour for $late ms, in sight under the layer: $seen"
exit 1
