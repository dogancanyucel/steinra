# Waits for a gap in the gate (no agent job running or waiting), then quits Steinra and installs the new build.
# If the install refuses (a job slipped in), the old Steinra is started again at once so no job waits on it.
# -Every: seconds between two looks. A look costs nothing beside the gap it would miss: at 60 s one of two minutes between
# two projects' jobs was half gone before it was seen (T259).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\install-in-gap.ps1 [-Every 3]
param([ValidateRange(1, 600)][int]$Every = 3)
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
$said = [datetime]::MinValue
while ($true) {
    $s = (steinra status) -join "`n"
    if ($s -match 'running: 0' -and $s -match 'waiting: 0') {
        "gap at $(Get-Date -Format HH:mm:ss)"
        powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\quit.ps1
        if ($LASTEXITCODE -ne 0) { "quit refused, waiting again"; Start-Sleep 30; continue }
        powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\install.ps1 -Start
        if ($LASTEXITCODE -eq 0) { "installed at $(Get-Date -Format HH:mm:ss)"; exit 0 }
        "install refused; starting the old Steinra again"
        schtasks /run /tn Steinra | Out-Null
        Start-Sleep 30
        continue
    }
    # A line now and then, so that whoever watches the log sees it alive (bg-guard ends a silent one after 30 min).
    if ((Get-Date) - $said -gt [timespan]::FromMinutes(5)) { "$(Get-Date -Format HH:mm:ss) jobs busy"; $said = Get-Date }
    Start-Sleep $Every
}
