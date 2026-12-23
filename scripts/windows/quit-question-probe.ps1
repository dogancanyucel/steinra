# T192 W6 probe: Steinra closing while one of its questions is open must leave no job slowed or paused behind it. The
# copy runs with the conductor forced to red (`--force-memory-short`, kept to ping by `--jobs-only`) and the game frame
# drawn (`--force-gamer-frame`). Two pings (150 s) this script starts are commands under the agent's session; the
# younger, least needed, is eased off (the most needed job never is; a gate job would wait while the laptop is hot or
# short: 92 C and 2.4 GB free kept one waiting, 2026-12-20). Stop... is pressed on the frame's job line by its exact
# screen-reader name (another session's blender was listed first, and its Stop... also holds "Stop"), and with the
# question open the strip gets quit.ps1's WM_CLOSE. After the copy is gone the younger ping's priority class and threads
# are read: Idle or suspended = left eased off with nobody to undo it (the bug), Normal and running = woken. Waits for a
# gap in the gate as lang-shots.ps1 does, quits the owner's Steinra, starts it again at the end; the pings are ended by pid.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\quit-question-probe.ps1 [-Exe <Steinra.exe>]
# Exit 0 woken, 1 left slowed or paused, 2 could not set up (named).
param([string]$Exe = '.build\out\Products\Release-windows-x86_64\Steinra.exe', [string]$Button = '')
. (Join-Path $PSScriptRoot 'common.ps1')
# Windows PowerShell reads a script without a byte order mark in the ANSI code page: the ellipsis is built, not typed.
if (-not $Button) { $Button = "Stop$([char]0x2026), PING" }
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class QuitQuestion {
  public delegate bool EnumProc(IntPtr window, IntPtr data);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr data);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassNameW(IntPtr window, System.Text.StringBuilder name, int size);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
  // A visible task dialog (#32770) of this process: the question is open.
  public static bool DialogOpen(uint pid) {
    bool found = false;
    EnumWindows((w, d) => {
      uint owner; GetWindowThreadProcessId(w, out owner);
      var name = new System.Text.StringBuilder(64); GetClassNameW(w, name, 64);
      if (owner == pid && IsWindowVisible(w) && name.ToString() == "#32770") { found = true; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
'@
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
$Exe = (Resolve-Path $Exe).Path
$uia = Join-Path $PSScriptRoot 'uia-rows.ps1'
$quit = Join-Path $PSScriptRoot 'quit.ps1'
while ($true) {
    $s = (steinra status) -join "`n"
    if ($s -match 'running: 0' -and $s -match 'waiting: 0') {
        powershell -NoProfile -ExecutionPolicy Bypass -File $quit
        if ($LASTEXITCODE -eq 0) { break }
        "$(Get-Date -Format HH:mm:ss) quit refused, waiting again"
    } else { "$(Get-Date -Format HH:mm:ss) jobs busy" }
    Start-Sleep 30
}
$result = 2
$first = $null
$ping = $null
try {
    $copy = Start-Process -FilePath $Exe -PassThru -ArgumentList @('--open-preview', '--force-gamer-frame',
        '--force-memory-short', '--jobs-only', 'ping.exe')
    Start-Sleep 3
    $first = Start-Process -FilePath ping -PassThru -WindowStyle Hidden -ArgumentList @('-n', '150', '127.0.0.1')
    Start-Sleep 3
    $ping = Start-Process -FilePath ping -PassThru -WindowStyle Hidden -ArgumentList @('-n', '150', '127.0.0.2')
    "copy $($copy.Id) $Exe; pings $($first.Id), $($ping.Id) (watched)"
    # A command is a row once 10 s old; the conductor's first step on red then slows the least needed job.
    $slowed = $false
    for ($i = 0; $i -lt 40 -and -not $slowed; $i++) {
        Start-Sleep 1
        $slowed = (Get-Process -Id $ping.Id).PriorityClass -eq 'Idle'
    }
    if (-not $slowed) { 'set up: the conductor never slowed the younger ping'; return }
    "younger ping slowed by the copy: $((Get-Process -Id $ping.Id).PriorityClass)"
    powershell -NoProfile -ExecutionPolicy Bypass -File $uia -ProcessId $copy.Id | Where-Object { $_ -match 'PING' } |
        ForEach-Object { "  $_" }
    powershell -NoProfile -ExecutionPolicy Bypass -File $uia -ProcessId $copy.Id -Invoke $Button -Exact | Out-Null
    $open = $false
    for ($i = 0; $i -lt 10 -and -not $open; $i++) { Start-Sleep 1; $open = [QuitQuestion]::DialogOpen([uint32]$copy.Id) }
    if (-not $open) { "set up: no question open after pressing '$Button'"; return }
    'question open; closing the strip'
    powershell -NoProfile -ExecutionPolicy Bypass -File $quit -Anyway -Seconds 20
    if (-not $copy.HasExited) { 'set up: the copy did not quit'; return }
    Start-Sleep 2
    $p = Get-Process -Id $ping.Id -ErrorAction SilentlyContinue
    if (-not $p) { 'set up: the younger ping ended (Stop went through?)'; return }
    $threads = @($p.Threads)
    $suspended = @($threads | Where-Object { $_.WaitReason -eq 'Suspended' }).Count
    "after the quit: priority $($p.PriorityClass), $suspended of $($threads.Count) threads suspended"
    $result = if ($p.PriorityClass -eq 'Normal' -and $suspended -eq 0) { 0 } else { 1 }
} finally {
    foreach ($p in @($first, $ping)) { if ($p) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
    if (Get-SteinraApp) { powershell -NoProfile -ExecutionPolicy Bypass -File $quit -Anyway | Out-Null }
    schtasks /run /tn Steinra | Out-Null
}
"result: $(@('woken', 'LEFT SLOWED OR PAUSED', 'could not set up')[$result])"
exit $result
