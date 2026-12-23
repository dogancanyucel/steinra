# T205: what becomes of a `steinra run` job when its console window is closed. A throwaway gate folder with a fresh state and a grant
# written once it asks plays Steinra, so his own is not asked; the job is Windows' Character Map, a program with a window of its own, which
# gets no console event. HOLDS: the job ended and its record is there, and says that it was stopped (T229: no whole run for the ledger).
# -CtrlC: Ctrl+C in the console instead, over a job that ends at it by itself (ping). Needs a debug build (test.ps1 makes one); about 10 s.
# Usage: console-close-probe.ps1 [-CtrlC] [-Exe <steinra-gate.exe>]
param([string]$Exe = (Join-Path $PSScriptRoot '..\..\.build\out\Products\Debug-windows-x86_64\steinra-gate.exe'), [switch]$CtrlC)
$command = if ($CtrlC) { 'ping.exe -n 60 127.0.0.1' } else { 'charmap.exe' }
$ErrorActionPreference = 'Stop'
Add-Type -Namespace P -Name W -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr w, uint m, IntPtr a, IntPtr b);
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t);
[DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add);
'@
$root = Join-Path $env:TEMP "steinra-close-$PID"; $gate = "$root\Steinra\gate"; $id = 'closeprobe'
'requests', 'grants', 'done', 'logs' | ForEach-Object { New-Item -ItemType Directory -Force "$gate\$_" | Out-Null }
$now = ([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalSeconds.ToString('F3', [Globalization.CultureInfo]::InvariantCulture)
[IO.File]::WriteAllText("$gate\state.json", "{`"time`":$now,`"pressure`":1,`"waiting`":[],`"running`":[]}")
$title = "steinra-close-probe-$PID"
$bat = "$root\go.cmd"
[IO.File]::WriteAllText($bat, "@title $title`r`n@set LOCALAPPDATA=$root`r`n@`"$((Resolve-Path $Exe).Path)`" run --id $id --name close -- $command 2>`"$root\said.txt`"`r`n")
try {
    # A shell in the background hands "ignore Ctrl+C" down to all it starts.
    [void][P.W]::SetConsoleCtrlHandler([IntPtr]::Zero, $false)
    $console = Start-Process conhost.exe -ArgumentList "cmd.exe /c `"$bat`"" -PassThru
    for ($i = 0; $i -lt 60 -and -not (Test-Path "$gate\requests\$id.json"); $i++) { Start-Sleep -Milliseconds 100 }
    [IO.File]::WriteAllText("$gate\grants\$id.json", "{`"id`":`"$id`",`"grantedAt`":$now}")
    $job = $null
    for ($i = 0; $i -lt 60 -and -not $job; $i++) { Start-Sleep -Milliseconds 250; $own = (Get-Content -Raw "$gate\requests\$id.json" -ErrorAction SilentlyContinue | ConvertFrom-Json).child.pid; if ($own) { $job = Get-Process -Id $own -ErrorAction SilentlyContinue } }
    if (-not $job) { "BLOCKED: the job never started: $(Get-Content "$root\said.txt" -ErrorAction SilentlyContinue)"; exit 2 }
    $window = [IntPtr]::Zero
    for ($i = 0; $i -lt 20 -and $window -eq [IntPtr]::Zero; $i++) { $window = [P.W]::FindWindowW('ConsoleWindowClass', $title); if ($window -eq [IntPtr]::Zero) { $console.Refresh(); $window = $console.MainWindowHandle }; Start-Sleep -Milliseconds 100 }
    if ($window -eq [IntPtr]::Zero) { 'BLOCKED: no console window found'; exit 2 }
    if ($CtrlC) {
        # From a process of its own: a program sits in one console at a time.
        $client = (Get-Content -Raw "$gate\requests\$id.json" | ConvertFrom-Json).client.pid
        [IO.File]::WriteAllText("$root\press.ps1", @"
Add-Type -Namespace P -Name C -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool FreeConsole(); [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint p); [DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add); [DllImport("kernel32.dll")] public static extern bool GenerateConsoleCtrlEvent(uint e, uint g);'
[void][P.C]::FreeConsole(); if (-not [P.C]::AttachConsole($client)) { exit 3 }
[void][P.C]::SetConsoleCtrlHandler([IntPtr]::Zero, `$true); if (-not [P.C]::GenerateConsoleCtrlEvent(0, 0)) { exit 4 }; Start-Sleep -Milliseconds 300
"@)
        $press = Start-Process powershell.exe -WindowStyle Hidden -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$root\press.ps1`""
        if ($press.ExitCode -ne 0) { "BLOCKED: Ctrl+C could not be sent ($($press.ExitCode))"; exit 2 }
    } else { [void][P.W]::PostMessageW($window, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
    $ended = $job.WaitForExit(7000); Start-Sleep 1
    $record = Test-Path "$gate\done\$id.json"
    $asked = Test-Path "$gate\requests\$id.json"
    $stopped = $record -and (Get-Content -Raw "$gate\done\$id.json" | ConvertFrom-Json).stopped -eq $true
    $word = if ($ended -and $record -and $stopped -and -not $asked) { 'HOLDS' } else { 'BROKEN' }
    "$word  $(if ($CtrlC) { 'Ctrl+C' } else { 'console closed' }): job ended $ended, record $record, says stopped $stopped, request left $asked"
    if ($word -eq 'BROKEN') { exit 1 }
} finally {
    if ($job -and -not $job.HasExited) { Stop-Process -Id $job.Id -Force -ErrorAction SilentlyContinue }
    if ($console -and -not $console.HasExited) { Stop-Process -Id $console.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500
    Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
}
