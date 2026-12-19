# Waits for a gap in the gate (no agent job running or waiting), then quits Steinra and installs the new build.
# If the install refuses (a job slipped in), the old Steinra is started again at once so no job waits on it.
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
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
    "$(Get-Date -Format HH:mm:ss) jobs busy"
    Start-Sleep 60
}
