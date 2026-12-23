# T192 W8 probe: holds Steinra's one-copy mutex the way a Steinra run as administrator does for a normal launch (open
# refused with access denied), without Windows' permission prompt: a DACL that lets everyone only wait on it. Then
# starts the given Steinra.exe with --background and reports whether it quit at once (fixed: exit 0 within 10 s) or
# stayed up as a "first copy" (the fault: it drew a strip and woke jobs). Run only while the owner's Steinra is quit
# (quit.ps1); the copy that stays up is ended by this script.
param([Parameter(Mandatory = $true)][string]$Exe, [int]$Seconds = 10)
$ErrorActionPreference = 'Stop'

$security = New-Object System.Security.AccessControl.MutexSecurity
$everyone = New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')
$rule = New-Object System.Security.AccessControl.MutexAccessRule($everyone,
    [System.Security.AccessControl.MutexRights]::Synchronize, [System.Security.AccessControl.AccessControlType]::Allow)
$security.AddAccessRule($rule)
$created = $false
$mutex = New-Object System.Threading.Mutex($false, 'Local\Steinra', [ref]$created, $security)
if (-not $created) { "BLOCKED: Local\Steinra already exists - quit the owner's Steinra first"; exit 2 }
try {
    $process = Start-Process -FilePath $Exe -ArgumentList '--background' -PassThru
    if ($process.WaitForExit($Seconds * 1000)) {
        "QUIT: the launch saw Steinra running and exited $($process.ExitCode) in under $Seconds s"
        exit 0
    }
    # Ended as its Quit does (WM_CLOSE to the strip), so its band and any job it touched are given back; forced only
    # when it does not end within 10 s.
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MutexProbeQuit {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string windowClass, string title);
  [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
}
'@
    $strip = [MutexProbeQuit]::FindWindowW('SteinraStrip', [NullString]::Value)
    if ($strip -ne [IntPtr]::Zero) { [void][MutexProbeQuit]::PostMessageW($strip, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
    if (-not $process.WaitForExit(10000)) { Stop-Process -Id $process.Id -Force }
    "STAYED: the launch took the refused mutex as first copy and ran $Seconds s (strip found: $($strip -ne [IntPtr]::Zero)); ended"
    exit 1
} finally {
    $mutex.Dispose()
}
