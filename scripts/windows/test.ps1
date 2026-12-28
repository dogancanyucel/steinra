# Runs the suite on Windows from the repository root (T51): PulseCore, PulseText and PulseWinProbes, the same root
# Package.swift the Mac builds, which picks Windows' targets itself (`#if os(Windows)`). One build, then the test bundles
# side by side, as the Mac's suite.sh: one after another they took 50 s, the longest alone 22 (2026-12-22). A bundle
# without results fails the run. Old result files are deleted first, so a count never reads a previous run. Then count:
#   python -I %USERPROFILE%\.claude\skills\count-tests\scripts\count_junit.py build <classes>
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\test.ps1 [-Filter <suite>] [-Jobs <compilers at once>]
# -Jobs: beside other sessions' work the build's memory decides how long it waits in Steinra's line: 5.0 GB with a compiler for each core.
param([string]$Filter = '', [int]$Jobs = 0)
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
    Remove-Item -Force build\tests*.xml, build\suite-*.log -ErrorAction SilentlyContinue
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $started = Get-Date
    # Windows PowerShell 5.1 turns a native tool's stderr line into a stopping error under 'Stop'; swift prints its
    # progress there.
    $ErrorActionPreference = 'Continue'
    if ($Filter) {
        & swift test --xunit-output build/tests.xml --filter $Filter 2>&1 | ForEach-Object { "$_" } | Out-File -Encoding utf8 build\test-output.log
        $code = $LASTEXITCODE
        # A name no suite has runs nothing and ends well: a mistyped one read as green (T223, D9).
        $n = 0
        foreach ($x in @(Get-ChildItem build -Filter 'tests*.xml')) { $n += [regex]::Matches([IO.File]::ReadAllText($x.FullName), '<testcase').Count }
        if ($n -gt 0) { "$n tests" }
        elseif ($code -eq 0) { $code = 1; "NO RESULTS: no test fits -Filter $Filter" }
        else {
            # A build that failed was told as a wrong name (T223).
            "NO TEST RAN: swift test ended $code"
            Get-Content -Encoding utf8 build\test-output.log | Where-Object { $_ -match 'error:' } | Select-Object -Last 6 | ForEach-Object { "  " + $_.Trim() }
        }
    } else {
        $atOnce = @(if ($Jobs -gt 0) { '-j', "$Jobs" })
        & swift build --build-tests @atOnce 2>&1 | ForEach-Object { "$_" } | Out-File -Encoding utf8 build\test-output.log
        $code = $LASTEXITCODE
        "build exit=$code seconds=$([math]::Round($watch.Elapsed.TotalSeconds, 1))"
        if ($code -eq 0) {
            # The bundles Package.swift names for Windows, asked of SwiftPM, so a new one is never left out.
            $package = (& swift package describe --type json 2>$null | Out-String | ConvertFrom-Json)
            $bundles = @($package.targets | Where-Object { $_.type -eq 'test' } | ForEach-Object { $_.name })
            if ($bundles.Count -eq 0) { $code = 1; 'NO TEST BUNDLES: swift package describe named none' }
            $runs = foreach ($b in $bundles) {
                $p = Start-Process swift -NoNewWindow -PassThru -RedirectStandardOutput "build\suite-$b.log" `
                    -RedirectStandardError "build\suite-$b.err.log" `
                    -ArgumentList 'test', '--skip-build', '--ignore-lock', '--filter', "^$b\.", '--xunit-output', "build/tests-$b.xml"
                $null = $p.Handle  # without it 5.1 forgets the exit code of a process that has ended
                [pscustomobject]@{ Name = $b; Process = $p }
            }
            foreach ($r in $runs) {
                $r.Process.WaitForExit()
                Get-Content -Encoding utf8 "build\suite-$($r.Name).log", "build\suite-$($r.Name).err.log" |
                    Out-File -Append -Encoding utf8 build\test-output.log
                $result = "build\tests-$($r.Name)-swift-testing.xml"
                $n = 0
                if (Test-Path $result) { $n = [regex]::Matches([IO.File]::ReadAllText((Resolve-Path $result)), '<testcase').Count }
                if ($r.Process.ExitCode -ne 0) { $code = 1; "FAILED $($r.Name) exit=$($r.Process.ExitCode)" }
                if ($n -eq 0) { $code = 1; "NO RESULTS $($r.Name)" } else { "$($r.Name): $n tests" }
            }
        }
    }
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
    if ($code -ne 0) {
        # Last of all: a look at the output's end showed only counts while two bundles had failed, and "all passed" was said of them (2026-12-23).
        $red = @(Get-Content -Encoding utf8 build\test-output.log | ForEach-Object { if ($_ -match 'Test (.+?) recorded an issue.*? at (\w+\.swift:\d+)') { "$($Matches[2]) $($Matches[1])" } } | Sort-Object -Unique)
        "RED, exit ${code}: $($red.Count) places, all of them in build\test-output.log"
        $red | Select-Object -First 12 | ForEach-Object { "  $_" }
    }
    exit $code
} finally {
    Pop-Location
    Clear-SwiftLeftovers
}
