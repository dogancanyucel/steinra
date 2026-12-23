# Tries fit-check.ps1's own arithmetic in seconds with a stand-in for Steinra.exe that answers as each case says (the real
# run takes minutes; its first parallel one read six good answers as none, 2026-12-22). Exit 0 = all held.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\fit-check-test.ps1
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
$all = @(Get-ChildItem Resources\Strings\*.json | Where-Object Name -ne 'notes.json').Count
$work = Join-Path $repo ('build\fit-test-' + [guid]::NewGuid())
New-Item -ItemType Directory -Force $work | Out-Null
$out = $work.Substring($repo.Length + 1) + '\out.tsv'
$failed = 0
# Arguments: %1 --show-main, %2 --fit-check, %3 the file, %4 --fit-part, %5 "<part>/<parts>". Two parts are used.
$clean = "@echo 0 cuts in 0 of LANGS languages> %3`r`n@exit 0"
$first = [math]::Ceiling($all / 2); $second = $all - $first
function Test-Case([string]$What, [string]$One, [string]$Two, [int]$Exit, [string]$Last) {
    "@if `"%~5`"==`"1/2`" goto one`r`n$Two`r`n:one`r`n$One`r`n" | Out-File -Encoding ascii "$work\stub.cmd"
    $said = powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\fit-check.ps1 -Out $out -Exe "$work\stub.cmd" -Parts 2 -TimeoutSeconds 20
    $code = $LASTEXITCODE
    $end = Get-Content "$repo\$out" -Tail 1
    $held = $code -eq $Exit -and $end -eq $Last
    "$(if ($held) { 'HOLDS ' } else { 'BROKEN' }) $What (exit $code, `"$end`")"
    if (-not $held) { $script:failed++; $said }
}
$a = $clean.Replace('LANGS', $first); $b = $clean.Replace('LANGS', $second)
Test-Case 'two clean parts are a pass' $a $b 0 "0 cuts in 0 of $all languages"
Test-Case 'a cut in one part is a cut' $a "@(echo de x 3 40 cut Wort& echo 1 cuts in 1 of $second languages)> %3`r`n@exit 1" 1 "1 cuts in 1 of $all languages"
Test-Case 'a part without a file is no pass' $a '@exit 0' 2 "0 cuts in 0 of $first languages"
Test-Case 'a part that stopped is no pass' $a '@exit 3' 2 "0 cuts in 0 of $first languages"
Test-Case 'a language nobody measured is no pass' $a $clean.Replace('LANGS', $second - 1) 2 "0 cuts in 0 of $($all - 1) languages"
Remove-Item -Recurse -Force $work
exit $failed
