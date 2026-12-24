# Who has the keyboard after a click on the strip (T267). Real clicks, so only while he is away; the pointer goes back to where it was, some eight seconds in all.
# 1: a click on the label opens the preview, which has the front. 2: a second click closes it: the program he was in must have the front again. 3: a right click opens
# the strip's menu, Esc closes it: the program again. The strip kept the front after 2 and 3, and what he typed went nowhere. 4: with the preview open, a click on the
# strip beside the label closes it, and 5: a right click and Esc do, and 6: Esc alone: the program again.
# HOLDS / BROKEN; NOT JUDGED (exit 2) when no other program has a window, or the preview or the menu never came.
# -Exe: a build not installed yet, tried on a measuring copy of it, whose strip lies over his (BROKEN on build 1899, whose style alone did not hold the strip back).
# Usage: powershell -NoProfile -STA -ExecutionPolicy Bypass -File scripts\windows\focus-probe.ps1 [-Exe .build\out\Products\Debug-windows-x86_64\Steinra.exe]
param([string]$Exe = '')
Add-Type @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class Front {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int l, t, r, b; }
  [StructLayout(LayoutKind.Sequential)] public struct P { public int x, y; }
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr w);
  [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr w);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, IntPtr p);
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool on);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, IntPtr t);
  [DllImport("user32.dll")] static extern IntPtr GetTopWindow(IntPtr w);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr w, uint c);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr w);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr w);
  [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr Style(IntPtr w, int i);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w, out R r);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out P p);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  // The highest window of a program with a place in the taskbar: neither topmost nor a tool window, and none of Steinra's.
  public static IntPtr Program() {
    for (IntPtr w = GetTopWindow(IntPtr.Zero); w != IntPtr.Zero; w = GetWindow(w, 2)) {
      long style = Style(w, -20).ToInt64(); var s = new StringBuilder(200); GetWindowTextW(w, s, 200);
      if (IsWindowVisible(w) && !IsIconic(w) && (style & (8 | 0x80 | 0x08000000)) == 0 && s.Length > 0 && !Class(w).StartsWith("Steinra")) return w;
    }
    return IntPtr.Zero;
  }
  // Windows lets no program of the background take the front: the call borrows the front window's input.
  public static void Take(IntPtr w) {
    uint its = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero), mine = GetCurrentThreadId();
    AttachThreadInput(mine, its, true); BringWindowToTop(w); SetForegroundWindow(w); AttachThreadInput(mine, its, false);
  }
  public static string Strip = "SteinraStrip";
  public delegate bool P2(IntPtr w, IntPtr d);
  [DllImport("user32.dll")] static extern bool EnumWindows(P2 p, IntPtr d);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint p);
  // The preview of the process the strip belongs to: beside a copy there are two.
  public static IntPtr Panel() {
    uint own; GetWindowThreadProcessId(FindWindowW(Strip, IntPtr.Zero), out own); IntPtr f = IntPtr.Zero;
    EnumWindows((w, d) => { uint p; GetWindowThreadProcessId(w, out p); if (p == own && Class(w) == "SteinraPreview") { f = w; return false; } return true; }, IntPtr.Zero); return f;
  }
  // A click in the middle of the label, the strip's one child, or on the strip a hand's breadth to its left.
  public static void Click(bool right, bool beside = false) {
    R r; GetWindowRect(GetWindow(FindWindowW(Strip, IntPtr.Zero), 5), out r); SetCursorPos(beside ? r.l - 200 : (r.l + r.r) / 2, (r.t + r.b) / 2); System.Threading.Thread.Sleep(60);
    mouse_event(right ? 8u : 2u, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(40); mouse_event(right ? 16u : 4u, 0, 0, 0, IntPtr.Zero);
  }
  public static void Esc() { keybd_event(27, 0, 0, IntPtr.Zero); keybd_event(27, 0, 2, IntPtr.Zero); }
  public static string Class(IntPtr w) { var s = new StringBuilder(200); GetClassNameW(w, s, 200); return s.ToString(); }
  public static string Say(IntPtr w) { return w == IntPtr.Zero ? "nobody" : Class(w); }
}
'@
[void][Front]::SetThreadDpiAwarenessContext([IntPtr](-4))
$program = [Front]::Program()
if ($program -eq [IntPtr]::Zero) { 'NOT JUDGED: no other program has a window open'; exit 2 }
$at = New-Object Front+P; [void][Front]::GetCursorPos([ref]$at)
$bad = 0; $unjudged = 0
function Judge([string]$what) {
    Start-Sleep -Milliseconds 700
    $now = [Front]::GetForegroundWindow()
    if ($now -eq $program) { "holds  ${what}: the program has the front" } else { "BROKEN ${what}: the front is with $([Front]::Say($now))"; $script:bad++ }
}
$copy = $null
try {
    if ($Exe) { $copy = Start-Process $Exe -PassThru -ArgumentList '--measuring-copy', '--background'; [Front]::Strip = 'SteinraStripCopy'; Start-Sleep 4 }
    $panel = [Front]::Panel()
    [Front]::Take($program); Start-Sleep -Milliseconds 400
    if ([Front]::GetForegroundWindow() -ne $program) { 'NOT JUDGED: the program did not take the front'; exit 2 }
    [Front]::Click($false); Start-Sleep -Milliseconds 900
    if (-not [Front]::IsWindowVisible($panel)) { 'NOT JUDGED: the preview did not open'; $unjudged++ }
    else {
        "the preview is open, the front is with $([Front]::Say([Front]::GetForegroundWindow()))"
        [Front]::Click($false); Start-Sleep -Milliseconds 300
        Judge "a second click on the label (the preview still open: $([Front]::IsWindowVisible($panel)))"
    }
    [Front]::Take($program); Start-Sleep -Milliseconds 400
    [Front]::Click($true); Start-Sleep -Milliseconds 700
    if ([Front]::FindWindowW('#32768', [IntPtr]::Zero) -eq [IntPtr]::Zero) { 'NOT JUDGED: the menu did not open'; $unjudged++ }
    else { [Front]::Esc(); Judge 'the menu closed with Esc' }
    foreach ($way in 'a click beside the label', 'a right click and Esc', 'Esc') {
        [Front]::Take($program); Start-Sleep -Milliseconds 500
        [Front]::Click($false); Start-Sleep -Milliseconds 900
        if (-not [Front]::IsWindowVisible($panel)) { "NOT JUDGED: the preview did not open for $way"; $unjudged++; continue }
        if ($way -like 'a right*') { [Front]::Click($true); Start-Sleep -Milliseconds 700; [Front]::Esc() } elseif ($way -eq 'Esc') { [Front]::Esc() } else { [Front]::Click($false, $true) }
        Start-Sleep -Milliseconds 400
        if ([Front]::IsWindowVisible($panel)) { "BROKEN ${way}: the preview is still open"; $bad++ }
        Judge "$way, the preview open"
    }
} finally {
    [Front]::Take($program); [void][Front]::SetCursorPos($at.x, $at.y)
    if ($copy -and -not $copy.HasExited) { Stop-Process -Id $copy.Id -Force -Confirm:$false }
}
if ($bad) { 'BROKEN'; exit 1 }
if ($unjudged) { 'NOT JUDGED'; exit 2 }
'HOLDS'
