# Steinra's start at Windows sign-in (T98): this user's Task Scheduler task `\Steinra`, starting the given Steinra.exe
# with --background, so only the strip appears. One source for install.ps1 (the laptop's builds) and the Setup's
# install and uninstall (T84), which ships this file. No admin. A reinstall keeps the user's choice: a task turned off
# stays off, and an old HKCU Run value turned off in Task Manager (StartupApproved byte, 2 on, 3 off) becomes a task
# turned off. The old Run value is removed: two starters at sign-in would race (DECISIONS "T98").
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File startup-task.ps1 -Exe <path to Steinra.exe> | -Remove
param([string]$Exe, [switch]$Remove)
$ErrorActionPreference = 'Stop'
# WinStartup.steinraTaskName and steinraTaskArgument (WinStartupTests ties them to these lines).
$taskName = 'Steinra'
$taskArgument = '--background'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$approvedKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$runName = 'Steinra'  # not words: a registry value's name

function Remove-OldRun {
    foreach ($key in $runKey, $approvedKey) {
        if (Get-ItemProperty $key -Name $runName -ErrorAction SilentlyContinue) { Remove-ItemProperty $key -Name $runName; "removed the old start at $key\$runName" }
    }
}

if ($Remove) {
    if (Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $taskName -TaskPath '\' -Confirm:$false; "removed task \$taskName"
    }
    Remove-OldRun
    exit 0
}
if (-not $Exe -or -not (Test-Path $Exe)) { throw "no Steinra.exe at '$Exe'" }
$folder = Split-Path $Exe
$user = "$env:USERDOMAIN\$env:USERNAME"
$oldTask = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
$approved = (Get-ItemProperty $approvedKey -Name $runName -ErrorAction SilentlyContinue).$runName
$keptOff = if ($oldTask) { -not $oldTask.Settings.Enabled } else { [bool]($approved -and ($approved[0] -band 1)) }
$action = New-ScheduledTaskAction -Execute $Exe -Argument $taskArgument -WorkingDirectory $folder
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
# Priority 4 is a normal process: Task Scheduler's default 7 starts it below normal, with low disk and memory
# priority, which would slow the strip and My jobs' conductor. No time limit; on battery too. A start that fails is
# tried again three times a minute apart; a crash after 60 s is Windows' restart's (T90).
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew -Priority 4 -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
$settings.Enabled = -not $keptOff
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
$task = Get-ScheduledTask -TaskName $taskName -TaskPath '\'
if ($task.Actions[0].Execute -ne $Exe -or $task.Actions[0].Arguments -ne $taskArgument) {
    throw "the sign-in task starts '$($task.Actions[0].Execute) $($task.Actions[0].Arguments)', not '$Exe $taskArgument': Steinra would not start at sign-in"
}
Remove-OldRun
$atSignIn = if ($task.Settings.Enabled) { 'on' } else { 'off, as chosen (Steinra -> Open at login turns it on)' }
"starts at sign-in: $atSignIn (Task Scheduler task \$taskName)"
