# Steinra's own cost on Windows against its budget (< 1 % CPU, < 60 MB steady): starts the release build, waits for it
# to settle, then samples Task Manager's "Memory" (PDH "Working Set - Private") and the CPU time it used. Pass the app's
# own flags after -AppArgs (`--open-preview` measures the preview open, `--show-main` the Running page).
# -Exe measures another build (a variant built with --scratch-path). The whole machine's CPU load is printed beside the
# result: on a busy laptop the same build swung 0.12-0.35 % closed (2026-11-22), so compare runs taken side by side.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\measure.ps1 [-Seconds 60] [-AppArgs '--show-main'] [-Exe <path>]
param([int]$Seconds = 60, [int]$WarmUp = 20, [string]$AppArgs = '', [string]$Exe = '')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$exe = if ($Exe) { $Exe } else { Join-Path $repo '.build\out\Products\Release-windows-x86_64\Steinra.exe' }
if (-not (Test-Path $exe)) { throw "no release build: swift build -c release --product Steinra" }
if (Get-SteinraApp) { throw 'Steinra is already running; quit it first (two strips would share the top edge)' }
# The app's own deadline lies well past the window: each sample's Get-Counter adds about a second to its sleep, and a
# 10 s margin ran out before the last sample of a 120 s run, which then read threads 0 and 0 MB (2026-11-28). The end
# of this script quits it.
$arguments = @('--exit-after', ($WarmUp + 2 * $Seconds + 60)) + ($AppArgs -split ' ' | Where-Object { $_ })
$process = Start-Process -FilePath $exe -ArgumentList $arguments -PassThru
Start-Sleep -Seconds $WarmUp
if ($process.HasExited) { throw "Steinra exited early with code $($process.ExitCode)" }
# PDH names a process instance by its file name, and the gate's steinra.exe answers to "Steinra" too (Windows' names
# ignore case): `\Process(Steinra)` read the gate's 1.85 MB on every sample (2026-11-28). The instance is found by its
# process id, again for each sample, since instance numbers (steinra#1) shift when a same-named process ends.
function Get-OwnCounter {
    $own = (Get-Counter '\Process(steinra*)\ID Process' -ErrorAction SilentlyContinue).CounterSamples |
        Where-Object { $_.CookedValue -eq $process.Id } | Select-Object -First 1
    if (-not $own) { throw "no PDH instance has Steinra's process id $($process.Id)" }
    $own.Path -replace 'id process$', 'working set - private'
}
$startCpu = $process.TotalProcessorTime.TotalSeconds
$samples = @()
$load = @()
$watch = [Diagnostics.Stopwatch]::StartNew()
while ($watch.Elapsed.TotalSeconds -lt $Seconds) {
    $read = (Get-Counter (Get-OwnCounter), '\Processor(_Total)\% Processor Time').CounterSamples
    $samples += $read[0].CookedValue / 1MB
    $load += $read[1].CookedValue
    Start-Sleep -Seconds ([math]::Max(1, [int]($Seconds / 10)))
}
if ($process.HasExited) { throw 'Steinra quit before the measurement ended: its numbers would be of a closed process' }
$process.Refresh()
$cpu = $process.TotalProcessorTime.TotalSeconds - $startCpu
$sorted = $samples | Sort-Object
$median = $sorted[[int](($sorted.Count - 1) / 2)]
"private working set MB: median {0:N2} (min {1:N2}, max {2:N2}, {3} samples)" -f $median, $sorted[0], $sorted[-1], $sorted.Count
"CPU: {0:N3} s in {1:N0} s = {2:N2} % of one core; threads {3}; working set {4:N1} MB; args '{5}'; machine load {6:N0} %" -f $cpu, $watch.Elapsed.TotalSeconds, ($cpu / $watch.Elapsed.TotalSeconds * 100), $process.Threads.Count, ($process.WorkingSet64 / 1MB), $AppArgs, (($load | Measure-Object -Average).Average)
# Quit as the owner's Quit Steinra does (WM_CLOSE to the strip), so it wakes and speeds up every job it paused or slowed;
# a hard Stop-Process left two jobs slowed and one paused until the next start (2026-11-28). Forced only if it hangs.
& (Join-Path $PSScriptRoot 'quit.ps1') | Out-Null
Stop-Process -Id $process.Id -ErrorAction SilentlyContinue
