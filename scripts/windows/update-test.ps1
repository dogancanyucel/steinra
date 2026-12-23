# Tries Steinra's self-update (T204, WinUpdateSwap) for real but beside his Steinra: a stand-in program with a window class of its
# own, real Inno Setups signed with a key made here and thrown away, all in a throwaway folder; never Steinra's AppId, folder,
# registry or mutex. Seven cases side by side, about 45 s:
#   good      the new one stays          -> installed; an agent's old `steinra.exe mcp` lives on
#   crash     the new one dies at once   -> the old one is back and runs
#   never     the new one shows no strip -> the old one is back and runs
#   hang      the new one shows its strip and then answers nothing -> the old one is back and runs
#   broken    the Setup fails            -> the old one is back and runs
#   tampered  one byte of the Setup differs -> refused; the old one was never closed
#   stubborn  the old one does not close -> busy; nothing changed
# Needs Inno Setup 6 and a debug build (scripts\windows\test.ps1 makes one). Exit 0 = all held.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\update-test.ps1 [-Only hang]
param([string]$Only)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$trial = Join-Path $repo '.build\out\Products\Debug-windows-x86_64\PulseUpdateTrial.exe'
if (-not (Test-Path $trial)) { throw "no ${trial}: run scripts\windows\test.ps1 first" }
$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 is not installed: winget install --id JRSoftware.InnoSetup --exact --scope user' }
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'User') + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
$work = Join-Path $env:TEMP ('steinra-update-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory $work | Out-Null
$failed = 0
try {
    # The stand-in: a window of the class in strip.txt, closing on WM_CLOSE; mode.txt says how it misbehaves. `mcp` just waits.
    Add-Type -OutputAssembly "$work\standin.exe" -OutputType WindowsApplication -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using System.Threading;
public static class P {
  delegate IntPtr Proc(IntPtr w, uint m, IntPtr a, IntPtr b);
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct WC { public uint style; public Proc proc; public int c1, c2; public IntPtr inst, icon, cur, brush; public string menu, name; }
  [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr w; public uint m; public IntPtr a, b; public uint t; public int x, y; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern ushort RegisterClassW(ref WC c);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowExW(uint e, string c, string t, uint s, int x, int y, int w, int h, IntPtr p, IntPtr m, IntPtr i, IntPtr l);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr DefWindowProcW(IntPtr w, uint m, IntPtr a, IntPtr b);
  [DllImport("user32.dll")] static extern int GetMessageW(out MSG m, IntPtr w, uint a, uint b);
  [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG m);
  [DllImport("user32.dll")] static extern void PostQuitMessage(int c);
  static Proc keep;
  public static int Main(string[] args) {
    if (args.Length > 0 && args[0] == "mcp") { Thread.Sleep(150000); return 0; }
    string here = AppDomain.CurrentDomain.BaseDirectory, mode = File.ReadAllText(here + "mode.txt").Trim(), strip = File.ReadAllText(here + "strip.txt").Trim();
    if (mode == "never") { Thread.Sleep(150000); return 0; }
    keep = (w, m, a, b) => { if (m == 0x10 && mode == "stubborn") return IntPtr.Zero; if (m == 2) PostQuitMessage(0); return DefWindowProcW(w, m, a, b); };
    var c = new WC { proc = keep, name = strip }; RegisterClassW(ref c);
    CreateWindowExW(0, strip, "trial", 0x80000000, 0, 0, 1, 1, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
    if (mode == "crash") new Thread(() => { Thread.Sleep(700); Environment.Exit(3); }).Start();
    if (mode == "hang") Thread.Sleep(150000);
    MSG g; while (GetMessageW(out g, IntPtr.Zero, 0, 0) > 0) DispatchMessageW(ref g);
    return 0;
  }
}
'@
    $maker = New-Object Security.Cryptography.ECDsaCng ([Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256))
    $maker.HashAlgorithm = [Security.Cryptography.CngAlgorithm]::Sha256
    $public = [Convert]::ToBase64String($maker.Key.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)[8..71])
    $cases = [ordered]@{ good = 'installed'; crash = 'putBack'; never = 'putBack'; hang = 'putBack'; broken = 'putBack'; tampered = 'refused'; stubborn = 'busy' }
    if ($Only) { foreach ($c in @($cases.Keys)) { if ($c -ne $Only) { $cases.Remove($c) } }; if (-not $cases.Count) { throw "no case '$Only'" } }
    $runs = foreach ($case in $cases.Keys) {
        $at = "$work\$case"; $app = "$at\app"; $new = "$at\new"; $update = "$at\update"
        New-Item -ItemType Directory "$app\bin", "$app\Strings", "$new\bin", $update | Out-Null
        foreach ($side in $app, $new) {
            Copy-Item "$work\standin.exe" "$side\Steinra.exe"; Copy-Item "$work\standin.exe" "$side\bin\steinra.exe"
            "SteinraTrial$case" | Out-File -Encoding ascii "$side\strip.txt"
        }
        'old' | Out-File -Encoding ascii "$app\part.dll"; 'new' | Out-File -Encoding ascii "$new\part.dll"
        'CFBundleShortVersionString=0.1.3' | Out-File -Encoding ascii "$app\version.txt"
        'CFBundleShortVersionString=0.1.4' | Out-File -Encoding ascii "$new\version.txt"
        $(if ($case -eq 'stubborn') { 'stubborn' } else { 'good' }) | Out-File -Encoding ascii "$app\mode.txt"
        $(if ($case -in 'crash', 'never', 'hang') { $case } else { 'good' }) | Out-File -Encoding ascii "$new\mode.txt"
        $stop = if ($case -eq 'broken') { "[Code]`r`nprocedure CurStepChanged(S: TSetupStep);`r`nbegin`r`n  if S = ssInstall then RaiseException('broken');`r`nend;" } else { '' }
        @"
[Setup]
AppName=Steinra update trial $case
AppVersion=0.1.4
DefaultDirName=$app
DisableDirPage=yes
PrivilegesRequired=lowest
Uninstallable=no
CreateUninstallRegKey=no
CloseApplications=yes
RestartApplications=no
OutputDir=$update
OutputBaseFilename=Steinra-0.1.4-Setup
[Files]
Source: "$new\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
[Run]
Filename: "{app}\Steinra.exe"; Parameters: "--background"; Flags: nowait; Check: WizardSilent
$stop
"@ | Out-File -Encoding utf8 "$at\trial.iss"
        $said = & $iscc /Q "$at\trial.iss" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "ISCC refused ${case}: $said" }
        $setup = "$update\Steinra-0.1.4-Setup.exe"
        $bytes = (Get-Item $setup).Length
        $statement = "Steinra update`nwindows`n0.1.4`n$bytes`n$((Get-FileHash $setup -Algorithm SHA256).Hash.ToLower())`n"
        [IO.File]::WriteAllText("$setup.sig", [Convert]::ToBase64String($maker.SignData([Text.Encoding]::ASCII.GetBytes($statement))))
        if ($case -eq 'tampered') { $f = [IO.File]::OpenWrite($setup); $f.Position = $bytes - 9; $f.WriteByte(0x5A); $f.Close() }
        $old = Start-Process "$app\Steinra.exe" -PassThru
        $mcp = Start-Process "$app\bin\steinra.exe" -ArgumentList 'mcp' -PassThru
        Start-Sleep -Milliseconds 300
        $p = Start-Process $trial -PassThru -WindowStyle Hidden -RedirectStandardOutput "$at\said.txt" -ArgumentList `
            "`"$update`"", "`"$app`"", '0.1.3', '0.1.4', $bytes, $public, "SteinraTrial$case"
        $null = $p.Handle
        [pscustomobject]@{ Case = $case; Wanted = $cases[$case]; App = $app; Old = $old; Mcp = $mcp; Trial = $p; Said = "$at\said.txt"; Update = $update }
    }
    foreach ($r in $runs) {
        if (-not $r.Trial.WaitForExit(90000)) { $r.Trial.Kill(); "BROKEN $($r.Case): the trial did not end in 90 s"; $failed++; continue }
        Start-Sleep -Milliseconds 600
        $said = (Get-Content $r.Said -Raw) -replace '\s+', ' '
        $now = @(Get-Process Steinra -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq "$($r.App)\Steinra.exe" })
        $version = (Get-Content "$($r.App)\version.txt" -Raw).Trim() -replace '.*=', ''
        $part = (Get-Content "$($r.App)\part.dll" -Raw).Trim()
        $new = $r.Wanted -eq 'installed'
        $untouched = $r.Wanted -in 'refused', 'busy'
        $held = $said -match "outcome=$($r.Wanted)\b" -and $now.Count -eq 1 -and $version -eq $(if ($new) { '0.1.4' } else { '0.1.3' }) -and
            $part -eq $(if ($new) { 'new' } else { 'old' }) -and -not $r.Mcp.HasExited -and ($untouched -eq (-not $r.Old.HasExited)) -and
            (Test-Path "$($r.App)\bin\steinra.exe")
        "$(if ($held) { 'HOLDS ' } else { 'BROKEN' }) $($r.Case): $said| running $($now.Count), version $version, part $part, first one $(if ($r.Old.HasExited) { 'closed' } else { 'still there' }), mcp $(if ($r.Mcp.HasExited) { 'ENDED' } else { 'alive' })"
        if (-not $held) { $failed++; Get-Content "$($r.Update)\setup.log" -Tail 6 -ErrorAction SilentlyContinue }
    }
} finally {
    Get-Process Steinra, PulseUpdateTrial -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$work\*" } | Stop-Process -Force -Confirm:$false
    Start-Sleep -Milliseconds 500
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
exit $failed
