# Quits the running Steinra the way its strip label's Quit Steinra does: WM_CLOSE to the strip window, then waits for
# the process to end. Needed before a test copy runs (one Steinra at a time: a second copy only opens the first one's
# window) and before install.ps1, which refuses while Steinra runs. Run outside the agent's sandbox: inside it the
# desktop's windows are not found.
# PowerShell passes $null to a P/Invoke string parameter as "", so FindWindowW would look for a window titled "" and
# find none; [NullString]::Value passes a real null (2026-11-28).
# An agent's `steinra run` job waiting or running needs Steinra to grant or watch it: quitting stalls a waiting job until
# Steinra is back (2026-11-28: a test copy's quits held another session's render), so the script refuses then, naming
# the jobs, unless -Anyway (start Steinra again as soon as the test is done).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\quit.ps1 [-Seconds 10] [-Anyway]
param([int]$Seconds = 10, [switch]$Anyway)
. (Join-Path $PSScriptRoot 'common.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SteinraQuit {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string windowClass, string title);
  [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
}
'@
if (-not (Get-SteinraApp)) { 'Steinra is not running'; exit 0 }
$jobs = @(Get-SteinraGate | Where-Object { -not (Test-SteinraMcp $_.Id) })
if ($jobs.Count -gt 0 -and -not $Anyway) {
    $jobs | ForEach-Object { "agent job: " + (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)").CommandLine }
    'Not quitting: an agent''s job waits for Steinra or runs under it. Wait until `steinra status` shows running: 0 and waiting: 0, or pass -Anyway and start Steinra again right after.'
    exit 2
}
$strip = [SteinraQuit]::FindWindowW('SteinraStrip', [NullString]::Value)
if ($strip -eq [IntPtr]::Zero) { 'Steinra runs but its strip window was not found (inside a sandbox?)'; exit 1 }
# WM_CLOSE with 1: back soon (T90) - a waiting job holds 2 min instead of opening this copy while install.ps1 replaces it.
[SteinraQuit]::PostMessageW($strip, 0x10, [IntPtr]1, [IntPtr]::Zero) | Out-Null
$deadline = (Get-Date).AddSeconds($Seconds)
while ((Get-SteinraApp) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
if (Get-SteinraApp) { "Steinra still runs after $Seconds s"; exit 1 }
'Steinra quit'
