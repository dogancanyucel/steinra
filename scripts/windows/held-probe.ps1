# T192 W9 probe: a held.json another program holds while Steinra starts. Starts a ping writing a line a second,
# suspends it, writes it into %LOCALAPPDATA%\Steinra\held.json as a dead Steinra would, holds that file without
# sharing (as a backup or a virus scanner may) while the given Steinra.exe starts with --background, lets go after
# -HoldSeconds, and reports whether the ping writes again (WOKEN: the start waited and read the list) or stays stopped
# (STAYED: the start read "nothing paused" - the fault). Then ends that Steinra as its Quit does, ends the ping and puts
# the owner's held.json back. Run only while the owner's Steinra is quit (quit.ps1).
param([Parameter(Mandatory = $true)][string]$Exe, [double]$HoldSeconds = 1, [int]$Seconds = 12)
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HeldProbe {
  [DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr process);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string windowClass, string title);
  [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
}
'@
if ([HeldProbe]::FindWindowW('SteinraStrip', [NullString]::Value) -ne [IntPtr]::Zero) {
    "BLOCKED: a Steinra strip is up - quit the owner's Steinra first"; exit 2
}
$folder = Join-Path $env:LOCALAPPDATA 'Steinra'
$held = Join-Path $folder 'held.json'
$backup = Join-Path $env:TEMP "held-probe-backup-$PID.json"
# quit.ps1 keeps the owner's own pauses in kept.json: the Steinra started here would not find them in the probe's held.json and wake them.
$kept = Join-Path $folder 'kept.json'
# Read into a variable first: Windows PowerShell hands `[]` on as one thing, and the probe was blocked after every quit (T223, F2-7).
$paused = if (Test-Path $kept) { Get-Content $kept -Raw | ConvertFrom-Json } else { @() }
if (@($paused).Count -gt 0) { "BLOCKED: the owner has jobs paused (kept.json)"; exit 2 }
$hadHeld = Test-Path $held
if ($hadHeld) { Copy-Item $held $backup -Force }
$out = Join-Path $env:TEMP "held-probe-ping-$PID.txt"
$ping = Start-Process -FilePath ping -ArgumentList '-n', '120', '127.0.0.1' -RedirectStandardOutput $out -PassThru -WindowStyle Hidden
$steinra = $null
try {
    Start-Sleep 2
    if ([HeldProbe]::NtSuspendProcess($ping.Handle) -ne 0) { throw "ping not suspended" }
    # Whole 100 ns ticks: Steinra wakes a key only when its start matches within 1 ms (WorkProbe).
    $started = ($ping.StartTime.ToUniversalTime().Ticks - 621355968000000000) / 1e7
    $json = '[{"pid":' + $ping.Id + ',"started":' + $started.ToString('R', [Globalization.CultureInfo]::InvariantCulture) + '}]'
    [IO.File]::WriteAllText($held, $json)
    $stream = [IO.File]::Open($held, 'Open', 'Read', 'None')
    try {
        $steinra = Start-Process -FilePath $Exe -ArgumentList '--background' -PassThru
        Start-Sleep -Milliseconds ([int]($HoldSeconds * 1000))
    } finally { $stream.Dispose() }
    Start-Sleep $Seconds
    $before = (Get-Item $out).Length
    Start-Sleep 3
    $after = (Get-Item $out).Length
    if ($after -gt $before) { "WOKEN: the ping writes again ($before -> $after B); held.json now: $(Get-Content $held -Raw)" }
    else { "STAYED: the ping is still stopped ($before -> $after B); held.json now: $(Get-Content $held -Raw)" }
} finally {
    $strip = [HeldProbe]::FindWindowW('SteinraStrip', [NullString]::Value)
    if ($strip -ne [IntPtr]::Zero) { [void][HeldProbe]::PostMessageW($strip, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
    if ($steinra -and -not $steinra.WaitForExit(10000)) { Stop-Process -Id $steinra.Id -Force }
    Stop-Process -Id $ping.Id -Force -ErrorAction SilentlyContinue
    if ($hadHeld) { Copy-Item $backup $held -Force; Remove-Item $backup } else { Remove-Item $held -ErrorAction SilentlyContinue }
    Remove-Item $out -ErrorAction SilentlyContinue
}
