# Pictures of the built copy's pages and preview in one language, for the eye pass after a text or drawing change
# (T200). Starts the copy once per page as a measuring copy (`--measuring-copy`, main.swift: beside the owner's
# Steinra, which keeps serving agents' jobs; it once quit his, and a job that came then could not open Steinra, F4
# 2026-12-20) with STEINRA_LANGUAGE set (`Language.forced`: spoken for that run only, the owner's stored pick
# untouched), shoots the copy's own windows by its process id with shot.ps1, and ends the copy by its id. Run outside
# the agent's sandbox.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\lang-shots.ps1 -Language hi
#        [-Pages jobs,history] [-OutDir build\lang-shots] [-Exe <copy>] [-Scale 0.6] [-CopyArgs '--force-cause stuck']
# -CopyArgs: the copy's own check arguments, split at spaces (Overview's cause card on a healthy machine, T152).
# Writes <OutDir>\<language>-<page>.png and <language>-preview.png. Exit 0 all shot, 1 a shot failed, 2 could not run.
param([Parameter(Mandatory = $true)][string]$Language, [string[]]$Pages = @('overview', 'jobs', 'history'),
      [string]$OutDir = 'build\lang-shots', [string]$Exe = '.build\out\Products\Release-windows-x86_64\Steinra.exe',
      [double]$Scale = 0.6, [string]$CopyArgs = '')
# `-File` hands "jobs,history" over as one string, not a list (2026-12-20: one picture named "hi-overview,history").
$Pages = @($Pages | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$copyList = @($CopyArgs -split ' ' | Where-Object { $_ })
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
if (-not (Test-Path $Exe)) { "no build at $Exe"; exit 2 }
New-Item -ItemType Directory -Force $OutDir | Out-Null
$failed = 0
$shoot = Join-Path $PSScriptRoot 'shot.ps1'
$copy = $null
try {
    foreach ($page in $Pages) {
        $extra = if ($page -eq $Pages[0]) { @('--open-preview') } else { @() }
        $env:STEINRA_LANGUAGE = $Language
        $copy = Start-Process -FilePath $Exe -PassThru `
            -ArgumentList (@('--measuring-copy', '--show-main', '--page', $page) + $extra + $copyList)
        Remove-Item Env:STEINRA_LANGUAGE
        Start-Sleep 4
        if ($copy.HasExited) { "the copy ended at once (exit $($copy.ExitCode))"; $failed++; continue }
        if ($extra) {
            $out = Join-Path $OutDir "$Language-preview.png"
            powershell -NoProfile -ExecutionPolicy Bypass -File $shoot -Out $out -Class SteinraPreview -ProcessId $copy.Id -Scale $Scale
            if ($LASTEXITCODE -ne 0) { $failed++ }
        }
        $out = Join-Path $OutDir "$Language-$page.png"
        powershell -NoProfile -ExecutionPolicy Bypass -File $shoot -Out $out -ProcessId $copy.Id -Scale $Scale
        if ($LASTEXITCODE -ne 0) { $failed++ }
        # A measuring copy holds no job, band or file to give back, so it is ended by its id; quit.ps1 finds Steinra
        # by the strip's class, which is the owner's.
        Stop-Process -Id $copy.Id -ErrorAction SilentlyContinue
        $copy = $null
    }
} finally {
    Remove-Item Env:STEINRA_LANGUAGE -ErrorAction SilentlyContinue
    if ($copy) { Stop-Process -Id $copy.Id -ErrorAction SilentlyContinue }
}
"shots in $OutDir, failed: $failed"
exit [int]($failed -gt 0)
