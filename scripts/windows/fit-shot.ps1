# Pictures of the text check's made-up states (FitStates.swift, T261), each in a language: what a sentence looks like where it wraps, without the owner's Steinra
# or his programs being touched. One measuring copy a picture, side by side, each window shot by itself (PrintWindow) wherever it stands.
# powershell -File scripts\windows\fit-shot.ps1 -Shots 'uninstall+after|de;preview+warning, memory|kn' [-Scroll 300] [-Out build\fit-shots] [-Exe <copy>]
param([Parameter(Mandatory)][string[]]$Shots, [double]$Scroll = 0, [string]$Out = 'build\fit-shots', [string]$Exe = '.build\out\Products\Release-windows-x86_64\Steinra.exe')
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class FitShot {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Ri, B; }
  public delegate bool P(IntPtr w, IntPtr d);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool EnumWindows(P p, IntPtr d);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr w, out uint p);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassNameW(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr w, out R r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr w, IntPtr dc, uint f);
  [DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr w, int i);
  // A window laid out from right to left (WS_EX_LAYOUTRTL) hands its pixels over as in a mirror, letters too: the picture is turned back.
  public static bool Mirrored(IntPtr w) { return (GetWindowLongW(w, -20) & 0x400000) != 0; }
  public static IntPtr Find(uint id, string name) { IntPtr f = IntPtr.Zero; EnumWindows((w, d) => { uint p; GetWindowThreadProcessId(w, out p); var s = new StringBuilder(64); GetClassNameW(w, s, 64); if (p == id && s.ToString() == name) f = w; return true; }, IntPtr.Zero); return f; }
}
'@
[void][FitShot]::SetProcessDPIAware()
Set-Location (Join-Path $PSScriptRoot '..\..')
New-Item -ItemType Directory -Force $Out | Out-Null
$Shots = @($Shots -split ';' | Where-Object { $_ })
$copies = foreach ($shot in $Shots) {
    $place, $language = $shot -split '\|'
    $name = ($place -replace '[^\w]+', '-') + '-' + $language
    $flag = Join-Path (Get-Location) "$Out\$name.at"
    Remove-Item $flag, "$Out\$name.png" -ErrorAction SilentlyContinue
    $p = Start-Process $Exe -PassThru -ArgumentList '--show-main', '--fit-check', "`"$flag`"", '--fit-part', '1/1', '--fit-language', $language, '--fit-hold', "`"$place`"", '--fit-scroll', $Scroll
    [pscustomobject]@{ place = $place; name = $name; flag = $flag; p = $p; at = Get-Date; class = $(if ($place -like 'preview*') { 'SteinraPreview' } else { 'SteinraMain' }) }
}
$bad = 0
while (@($copies | Where-Object { $_.flag }).Count) {
    foreach ($c in $copies | Where-Object { $_.flag }) {
        if ((Test-Path $c.flag) -and (Get-Content $c.flag -Raw) -eq $c.place) {
            $w = [FitShot]::Find([uint32]$c.p.Id, $c.class); $r = New-Object FitShot+R
            [void][FitShot]::GetWindowRect($w, [ref]$r)
            $b = New-Object System.Drawing.Bitmap ($r.Ri - $r.L), ($r.B - $r.T); $g = [System.Drawing.Graphics]::FromImage($b); $dc = $g.GetHdc()
            [void][FitShot]::PrintWindow($w, $dc, 2); $g.ReleaseHdc($dc); if ([FitShot]::Mirrored($w)) { $b.RotateFlip([System.Drawing.RotateFlipType]::RotateNoneFlipX) }
            $b.Save((Join-Path (Get-Location) "$Out\$($c.name).png")); $g.Dispose(); $b.Dispose()
            # A window that answered with nothing is a black picture of a few kB.
            if ((Get-Item "$Out\$($c.name).png").Length -lt 9000) { "empty picture: $($c.place)"; $bad++ } else { "$Out\$($c.name).png" }
            $c.flag = $null; if (-not $c.p.HasExited) { Stop-Process -Id $c.p.Id -Force -Confirm:$false -ErrorAction SilentlyContinue }
        } elseif ($c.p.HasExited -or ((Get-Date) - $c.at).TotalSeconds -gt 90) { "no picture of $($c.place): no such state, or not reached in 90 s"; $bad++; if (-not $c.p.HasExited) { Stop-Process -Id $c.p.Id -Force -Confirm:$false }; $c.flag = $null }
    }
    Start-Sleep -Milliseconds 200
}
Remove-Item "$Out\*.at" -ErrorAction SilentlyContinue
exit $bad
