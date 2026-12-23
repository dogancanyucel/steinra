# Tries packaging\windows\jobs.iss (T202, G4-2) with a small Setup of its own in a throwaway folder: never Steinra's
# AppId, folder, PATH or registry. A stand-in named steinra.exe runs as a job's client does while the silent Setup comes:
#   guarded, job running  -> Setup ends without installing, the stand-in lives
#   guarded, mcp only     -> Setup installs (a server holds no job)
#   guarded, nothing runs -> Setup installs
#   unguarded, job running -> what an upgrade did before (printed, not judged: Windows decides whom it closes)
# Needs Inno Setup 6 and a python.exe. Exit 0 = all held.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\setup-jobs-test.ps1
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 is not installed: winget install --id JRSoftware.InnoSetup --exact --scope user' }
$home0 = & python -I -c "import sys; print(sys.base_prefix)"
$work = Join-Path $env:TEMP ('steinra-setup-' + [guid]::NewGuid())
$app = Join-Path $work 'app'
New-Item -ItemType Directory -Force "$app\bin", "$work\new" | Out-Null
$failed = 0
try {
    # python.exe under the client's name: `steinra.exe run` runs the file `run` beside it, a two-minute wait.
    Copy-Item "$home0\python.exe" "$app\bin\steinra.exe"
    Get-ChildItem "$home0\*.dll" | Copy-Item -Destination "$app\bin"
    'import time; time.sleep(120)' | Out-File -Encoding ascii "$app\bin\run"
    Copy-Item "$app\bin\run" "$app\bin\mcp"
    Copy-Item "$home0\python.exe" "$work\new\steinra.exe"
    foreach ($kind in 'guarded', 'unguarded') {
        $include = if ($kind -eq 'guarded') { "#define JobsScript `"$repo\scripts\windows\setup-jobs.ps1`"`r`n#include `"$repo\packaging\windows\jobs.iss`"" } else { '' }
        @"
[Setup]
AppName=Steinra jobs trial
AppVersion=1
DefaultDirName=$app
PrivilegesRequired=lowest
Uninstallable=no
CreateUninstallRegKey=no
CloseApplications=yes
RestartApplications=no
OutputDir=$work
OutputBaseFilename=$kind
[Files]
Source: "$work\new\steinra.exe"; DestDir: "{app}\bin"; Flags: ignoreversion
$include
"@ | Out-File -Encoding utf8 "$work\$kind.iss"
        $said = & $iscc /Q "$work\$kind.iss" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "ISCC refused ${kind}: $said" }
    }
    function Invoke-Trial([string]$Kind, [string]$Client) {
        $p = $null
        if ($Client) {
            $env:PYTHONHOME = $home0
            $p = Start-Process "$app\bin\steinra.exe" -ArgumentList $Client -WorkingDirectory "$app\bin" -WindowStyle Hidden -PassThru
            $env:PYTHONHOME = $null
            Start-Sleep -Milliseconds 800
            if ($p.HasExited) { throw "the stand-in did not stay up (exit $($p.ExitCode))" }
        }
        $s = Start-Process "$work\$Kind.exe" -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$work\$Kind-$Client.log" -PassThru
        if (-not $s.WaitForExit(60000)) { $s.Kill(); throw "the trial Setup did not end in 60 s" }
        $alive = $p -and -not $p.HasExited
        if ($alive) { $p.Kill(); $p.WaitForExit() }
        return @{ exit = $s.ExitCode; alive = $alive }
    }
    function Assert-Held([string]$What, [bool]$Held, $Got) {
        "$(if ($Held) { 'HOLDS ' } else { 'BROKEN' }) $What (Setup exit $($Got.exit), client alive: $($Got.alive))"
        if (-not $Held) { $script:failed++ }
    }
    $r = Invoke-Trial 'unguarded' 'run'; "before  without the guard, job running (Setup exit $($r.exit), client alive: $($r.alive))"
    $r = Invoke-Trial 'guarded' 'run'; Assert-Held 'a running job stops Setup and lives on' ($r.exit -ne 0 -and $r.alive) $r
    $r = Invoke-Trial 'guarded' 'mcp'; Assert-Held 'a server alone does not stop Setup' ($r.exit -eq 0) $r
    $r = Invoke-Trial 'guarded' ''; Assert-Held 'with nothing running Setup installs' ($r.exit -eq 0) $r
} finally {
    Get-Process steinra -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$work\*" } | Stop-Process -Force -Confirm:$false
    Start-Sleep -Milliseconds 300
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
exit $failed
