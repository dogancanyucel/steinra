# Builds build\probe\CloseProbe.exe, a test window for Steinra's Quit and Force Quit on Windows (T51): it sits outside
# Windows' folder with a visible window, so Free up memory offers it a Quit. With -stubborn it refuses the normal quit
# (WM_CLOSE: FormClosing is cancelled), so "still open" and Force Quit… show; without it, it closes when asked. It holds
# nothing, so a force quit loses nothing. Kept in the repository: the scratchpad copy of 2026-11-22 was lost and had to be
# written again on 2026-11-28.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\make-probe.ps1
#        then: build\probe\CloseProbe.exe [-stubborn]
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$out = Join-Path $repo 'build\probe\CloseProbe.exe'
New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
$code = @'
using System; using System.Linq; using System.Windows.Forms;
public static class Program {
  [STAThread] public static void Main(string[] args) {
    bool stubborn = args.Contains("-stubborn");
    var f = new Form { Text = stubborn ? "Close probe (refuses to close)" : "Close probe", Width = 320, Height = 160 };
    // Every close is refused: a WM_CLOSE posted by another program does not arrive as UserClosing (measured
    // 2026-11-28), so a reason filter let it close.
    if (stubborn) f.FormClosing += (s, e) => { e.Cancel = true; };
    Application.Run(f);
  }
}
'@
Add-Type -TypeDefinition $code -ReferencedAssemblies System.Windows.Forms, System.Core -OutputAssembly $out -OutputType WindowsApplication
"built $out"
