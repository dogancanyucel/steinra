# Tries fit-check.ps1's own arithmetic in seconds with a stand-in for Steinra.exe that answers as each case says (the real
# run takes minutes; its first parallel one read six good answers as none, 2026-12-22). The cases run side by side.
# -Exe <Steinra.exe>: also the check itself, on a copy of that program with a word planted in one sentence of each place
# below, too long for any room: a place that does not name it is not measured (T260: Health check stood empty in every
# language, and "0 cuts" said nothing of it). "place|kind": the fault it makes there is of that kind, whoever's text it
# hits - a button past the edge, one over part of a row, a name left with no room, lines higher than their place (T264).
# Exit 0 = all held.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\fit-check-test.ps1 [-Exe <Steinra.exe>]
param([string]$Exe = '')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
$all = @(Get-ChildItem Resources\Strings\*.json | Where-Object Name -ne 'notes.json').Count
$work = Join-Path $repo ('build\fit-test-' + [guid]::NewGuid())
New-Item -ItemType Directory -Force $work | Out-Null
$failed = 0
# Arguments: %1 --show-main, %2 --fit-check, %3 the file, %4 --fit-part, %5 "<part>/<parts>". Two parts are used.
$clean = "@echo en`tx`t`t`t`tseen> `"%~3.texts`"`r`n@echo 0 cuts in 0 of LANGS languages> %3`r`n@exit 0"
# Stands in for fit-unseen.py: a text named "hole" is a sentence nothing measured.
"import sys`nt = open(sys.argv[1]).read()`nassert t.strip(), 'no English text'`nprint('listed')`nsys.exit(3 if 'hole' in t else 0)" | Out-File -Encoding ascii "$work\unseen.py"
$first = [math]::Ceiling($all / 2); $second = $all - $first
$a = $clean.Replace('LANGS', $first); $b = $clean.Replace('LANGS', $second)
# Of languages named one by one each part has its own; what it measured stands beside its result.
$one = $clean.Replace('LANGS', 1)
$cases = @(
    @{ What = 'two clean parts are a pass'; One = $a; Two = $b; Exit = 0; Last = "0 cuts in 0 of $all languages" }
    @{ What = 'a cut in one part is a cut'; One = $a; Two = "@(echo de x 3 40 cut Wort& echo 1 cuts in 1 of $second languages)> %3`r`n@exit 1"; Exit = 1; Last = "1 cuts in 1 of $all languages" }
    @{ What = 'a sentence a page draws and nothing measured is no pass'; One = $a; Two = $b.Replace('seen', 'hole'); Exit = 1; Last = "0 cuts in 0 of $all languages" }
    @{ What = 'no English text to look through is no pass'; One = $a.Replace("en`t", "de`t"); Two = $b.Replace("en`t", "de`t"); Exit = 2; Last = "0 cuts in 0 of $all languages" }
    @{ What = 'a part without a file is no pass'; One = $a; Two = '@exit 0'; Exit = 2; Last = "0 cuts in 0 of $first languages" }
    @{ What = 'a part that stopped is no pass'; One = $a; Two = '@exit 3'; Exit = 2; Last = "0 cuts in 0 of $first languages" }
    @{ What = 'a language nobody measured is no pass'; One = $a; Two = $clean.Replace('LANGS', $second - 1); Exit = 2; Last = "0 cuts in 0 of $($all - 1) languages" }
    @{ What = 'two languages by name, and their texts'; One = $one; Two = $one; Exit = 0; Last = '0 cuts in 0 of 2 languages'; Languages = 'ta,ml'; Texts = 2 }
    @{ What = 'one of two named languages not measured is no pass'; One = $one; Two = $clean.Replace('LANGS', 0); Exit = 2; Last = '0 cuts in 0 of 1 languages'; Languages = 'ta,ml' }
)
for ($n = 0; $n -lt $cases.Count; $n++) {
    $c = $cases[$n]; $c.Folder = "$work\$n"
    New-Item -ItemType Directory -Force $c.Folder | Out-Null
    "@if `"%~5`"==`"1/2`" goto one`r`n$($c.Two)`r`n:one`r`n$($c.One)`r`n" | Out-File -Encoding ascii "$($c.Folder)\stub.cmd"
    $out = $c.Folder.Substring($repo.Length + 1)
    $said = '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'scripts\windows\fit-check.ps1', '-Out', "$out\out.tsv", '-Exe', "`"$($c.Folder)\stub.cmd`"", '-Parts', 2, '-TimeoutSeconds', 60, '-Unseen', "`"$work\unseen.py`""
    if ($c.Languages) { $said += '-Languages', $c.Languages }
    if ($c.Texts) { $said += '-Texts', "$out\texts.txt" }
    $c.Process = Start-Process powershell -ArgumentList $said -PassThru -NoNewWindow -RedirectStandardOutput "$($c.Folder)\said.txt"
    $null = $c.Process.Handle  # kept open, or Windows PowerShell gives no exit code
}
if ($Exe) {
    # One sentence of each place, and that place's name in the check's lines.
    $planted = [ordered]@{
        healthBackupNoneWindows = 'health+sample0'; healthBackupOneDriveWindows = 'health+sample1'; healthBackupOneDrivePartWindows = 'health+sample2'
        healthBackupFileHistoryWindows = 'health+sample3'; runningReading = 'crashes+reading'
        lfNone = 'uninstall+leftovers, none'; unNothingLeftWindows = 'uninstall+after, none'; loginMissingWindows = 'login+rows'; sidebarSponsor = 'overview+rail open|outside'
        gameLowered = 'overview+game, one'; laptopVisualHDR = 'laptop+laptop, zones'; gamerSaved = 'preview+gamer, saved'; crashesReportGoneWindows = 'crashes+rows'
        reportNoAlertExplainedWindows = 'report+no alert'; reportGroupsNotYet = 'history+none'
        bgFilterAll = 'background|outside'; unUninstall = 'uninstall+list|over'; loginDontOpen = 'login+rows|squeezed'; warningJob = 'preview+warning, job|tall'
    }
    $copy = "$work\planted"
    New-Item -ItemType Directory -Force "$copy\Strings" | Out-Null
    Copy-Item $Exe "$copy\Steinra.exe"
    Get-ChildItem Resources\Strings\*.json | Where-Object Name -ne 'notes.json' | Copy-Item -Destination "$copy\Strings"
    $words = [IO.File]::ReadAllText("$copy\Strings\en.json")
    $n = 0
    foreach ($key in $planted.Keys) {
        $long = if ($planted[$key] -like '*|tall') { "Q$n" + ' many words' * 40 } else { "Q$n" + 'W' * 120 }; $n++
        $new = [regex]::Replace($words, "(`"$key`"\s*:\s*`")", ('${1}' + $long + ' '))
        if ($new -eq $words) { "BROKEN no sentence $key in the catalog"; $failed++ }
        $words = $new
    }
    [IO.File]::WriteAllText("$copy\Strings\en.json", $words, (New-Object Text.UTF8Encoding $false))
    $said = powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\fit-check.ps1 -Out "$($copy.Substring($repo.Length + 1))\out.tsv" -Exe "$copy\Steinra.exe" -Languages en
    $found = @(Get-Content "$copy\out.tsv" -Encoding UTF8 -ErrorAction SilentlyContinue)
    $n = 0
    foreach ($key in $planted.Keys) {
        $place, $kind = $planted[$key] -split '\|'
        $held = @($found | Where-Object { $f = $_ -split "`t"; $f.Count -gt 5 -and $f[1] -eq $place -and $(if ($kind) { $f[4] -eq $kind } else { $f[5] -like "*Q$($n)WWW*" }) }).Count -gt 0
        "$(if ($held) { 'HOLDS ' } else { 'BROKEN' }) the check itself finds $(if ($kind) { "what is '$kind'" } else { 'a word too long' }) at $place ($key)"
        if (-not $held) { $failed++ }
        $n++
    }
    if ($failed) { $said }
}
foreach ($c in $cases) {
    if (-not $c.Process.WaitForExit(90000)) { Stop-Process -Id $c.Process.Id -Force -Confirm:$false }
    $code = $c.Process.ExitCode
    $end = Get-Content "$($c.Folder)\out.tsv" -Tail 1 -ErrorAction SilentlyContinue
    $texts = @(Get-Content "$($c.Folder)\texts.txt" -ErrorAction SilentlyContinue).Count
    $held = $code -eq $c.Exit -and $end -eq $c.Last -and $texts -eq [int]$c.Texts
    "$(if ($held) { 'HOLDS ' } else { 'BROKEN' }) $($c.What) (exit $code, `"$end`"$(if ($c.Texts) { ", $texts texts" }))"
    if (-not $held) { $failed++; Get-Content "$($c.Folder)\said.txt" }
}
Remove-Item -Recurse -Force $work
exit $failed
