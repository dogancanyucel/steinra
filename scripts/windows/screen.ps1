# T63 check helper: reads or sets the primary display's scale step and the Windows light/dark theme.
# Scale uses SPI_GETLOGICALDPIOVERRIDE / SPI_SETLOGICALDPIOVERRIDE (0x9E / 0x9F): a step relative to Windows' recommended
# scale, the call Windows' own Settings makes for the primary display. Theme is the Personalize key plus the broadcast
# Settings sends.
param([string]$Action = 'read', [int]$Step = 0, [int]$Light = -1)
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Screen63 {
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, int b, ref int c, uint d);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, int b, IntPtr c, uint d);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
  [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
}
'@
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
function Show-State {
  $step = 0; [void][Screen63]::SystemParametersInfo(0x9E, 0, [ref]$step, 0)
  $p = Get-ItemProperty $key
  "step=$step systemdpi=$([Screen63]::GetDpiForSystem()) appsLight=$($p.AppsUseLightTheme) systemLight=$($p.SystemUsesLightTheme)"
}
if ($Action -eq 'scale') {
  [void][Screen63]::SystemParametersInfo(0x9F, $Step, [IntPtr]::Zero, 1)
}
if ($Action -eq 'theme') {
  Set-ItemProperty $key AppsUseLightTheme $Light
  Set-ItemProperty $key SystemUsesLightTheme $Light
  $r = [IntPtr]::Zero
  [void][Screen63]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [IntPtr]::Zero, 'ImmersiveColorSet', 2, 3000, [ref]$r)
}
Show-State
