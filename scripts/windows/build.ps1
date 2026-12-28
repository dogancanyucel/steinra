# Builds the Windows app for release from the repository root (T100): `swift build -c release`, then the same check as
# test.ps1 that no source was saved while it compiled (an object built from a file's older text would ship).
# Output: .build\out\Products\Release-windows-x86_64\Steinra.exe and steinra-gate.exe.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\build.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
# A new terminal may not have the user's PATH and SDKROOT from the Swift installer yet.
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'User') + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
$env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT', 'User')
Push-Location $repo
try {
    New-Item -ItemType Directory -Force build | Out-Null
    Update-StaleStamps | ForEach-Object { "restamped, its text changed but its date did not: $_" }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $started = Get-Date
    $ErrorActionPreference = 'Continue'
    & swift build -c release 2>&1 | ForEach-Object { "$_" } | Out-File -Encoding utf8 build\build-output.log
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    "swift build exit=$code seconds=$([math]::Round($watch.Elapsed.TotalSeconds, 1)) log=build\build-output.log"
    Select-String -Path build\build-output.log -Pattern 'error:|warning:' | Where-Object { $_.Line -notmatch 'symbolic link' } |
        ForEach-Object { $_.Line }
    $changed = Test-SourcesChanged $started
    if ($changed.Count -gt 0) {
        "SOURCES CHANGED DURING THE BUILD - Steinra.exe may hold their older text, files stamped for a rebuild; run again:"
        $changed | ForEach-Object { "  " + $_.FullName.Substring($repo.Length + 1) }
        exit 3
    }
    # The number the installed copy shows is this build's (install.ps1): an install waits for a gap between the agents' jobs, and a commit
    # made meanwhile gave the older program the newer number (T223).
    if ($code -eq 0) { git rev-list --count HEAD | Set-Content -Encoding ascii .build\out\Products\Release-windows-x86_64\build-number.txt }
    exit $code
} finally {
    Pop-Location
    Clear-SwiftLeftovers
}
