# Runs the suite on Windows from the repository root (T51): PulseCore, PulseText and PulseWinProbes, the same root
# Package.swift the Mac builds, which picks Windows' targets itself (`#if os(Windows)`). Old result files are deleted
# first, so a count never reads a previous run. Then count:
#   python -I %USERPROFILE%\.claude\skills\count-tests\scripts\count_junit.py build <classes>
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\test.ps1 [-Filter <suite>]
param([string]$Filter = '')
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
    Remove-Item -Force build\tests*.xml -ErrorAction SilentlyContinue
    $swiftArgs = @('test', '--xunit-output', 'build/tests.xml')
    if ($Filter) { $swiftArgs += @('--filter', $Filter) }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $started = Get-Date
    # Windows PowerShell 5.1 turns a native tool's stderr line into a stopping error under 'Stop'; swift prints its
    # progress there.
    $ErrorActionPreference = 'Continue'
    & swift @swiftArgs 2>&1 | ForEach-Object { "$_" } | Out-File -Encoding utf8 build\test-output.log
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    "swift test exit=$code seconds=$([math]::Round($watch.Elapsed.TotalSeconds, 1)) log=build\test-output.log"
    Get-ChildItem build -Filter 'tests*.xml' | ForEach-Object { "result file: $($_.Name) $($_.Length) bytes" }
    $changed = Test-SourcesChanged $started
    if ($changed.Count -gt 0) {
        # The result files are deleted too: a count read from them would pass a run that tested old code.
        Remove-Item -Force build\tests*.xml -ErrorAction SilentlyContinue
        "SOURCES CHANGED DURING THE RUN - result invalid, files stamped for a rebuild; run again:"
        $changed | ForEach-Object { "  " + $_.FullName.Substring($repo.Length + 1) }
        exit 3
    }
    exit $code
} finally {
    Pop-Location
}
