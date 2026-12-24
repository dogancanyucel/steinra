# Texts wider than their room on every main-window page in every language at the 820 pt minimum (T185, FitCheck.swift).
# Runs the built copy with --fit-check beside the owner's Steinra: a measuring copy takes no one-Steinra claim, wakes
# no job and writes nothing (main.swift `measuringCopy`), so his Steinra keeps serving agents' jobs. It once quit his
# for five minutes, and a Cairn job that came then could not open Steinra (2026-12-20). Prints the last line (the
# counts) and the file's path. -Exe: the copy to check (default: the release build). -Parts: how many copies share the
# languages side by side; one took 674 s and, on a warm laptop, passed its 900 s with no result (2026-12-22). A part
# without a result, or languages that do not add up to the catalogs, is no pass. -Languages ta,ml: these alone, after a
# change of their words; before an install all of them. With English among them fit-unseen.py says at the end which
# sentences a page draws in a state no run made: "0 cuts" said nothing of 506 of 1039 (T261). -Texts <file>: every text
# measured, a line each, to hold two builds beside each other. Exit: 0 nothing cut and nothing unseen, 1 what is stands
# in the output, 2 could not run.
param([string]$Out = 'build\fit-check.tsv', [string]$Exe = '.build\out\Products\Release-windows-x86_64\Steinra.exe',
      [int]$TimeoutSeconds = 900, [ValidateRange(1, 12)][int]$Parts = 6, [string[]]$Languages = @(), [string]$Texts = '',
      [string]$Unseen = 'scripts\windows\fit-unseen.py')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
if (-not (Test-Path $Exe)) { "no build at $Exe"; exit 2 }
$full = Join-Path $repo $Out
Remove-Item $full, "$full.part*" -ErrorAction SilentlyContinue
$Languages = @($Languages -split ',' | Where-Object { $_ })  # -File hands "ta,ml" over as one word
if ($Languages) { $Parts = [math]::Min($Parts, $Languages.Count) }
$started = Get-Date
$copies = 1..$Parts | ForEach-Object {
    $file = "$full.part$_"
    $said = @('--show-main', '--fit-check', "`"$file`"", '--fit-part', "$_/$Parts")
    if ($Languages) { $said += '--fit-language', ($Languages -join ',') }
    $said += '--fit-texts', "`"$file.texts`""
    if ($Texts) { $said += '--fit-texts-all' }
    $p = Start-Process -FilePath $Exe -ArgumentList $said -PassThru
    $null = $p.Handle  # kept open, or Windows PowerShell gives no exit code
    [pscustomobject]@{ n = $_; file = $file; process = $p }
}
$lines = @(); $cuts = 0; $cutLanguages = 0; $languagesRead = 0; $bad = $false
foreach ($c in $copies) {
    $left = [math]::Max(0, $TimeoutSeconds - ((Get-Date) - $started).TotalSeconds)
    if (-not $c.process.WaitForExit([int]($left * 1000))) {
        Stop-Process -Id $c.process.Id -Force -Confirm:$false; "part $($c.n) timed out after $TimeoutSeconds s"; $bad = $true; continue
    }
    $read = @(if (Test-Path $c.file) { Get-Content $c.file -Encoding UTF8 })  # @() outside: one line alone came back as text
    if ($c.process.ExitCode -notin 0, 1 -or -not $read -or $read[-1] -notmatch '^(\d+) cuts in (\d+) of (\d+) languages$') {
        "part $($c.n) gave no result (exit $($c.process.ExitCode))"; $bad = $true; continue
    }
    $cuts += [int]$Matches[1]; $cutLanguages += [int]$Matches[2]; $languagesRead += [int]$Matches[3]
    $lines += @($read | Select-Object -SkipLast 1)
}
"fit-check seconds=$([int]((Get-Date) - $started).TotalSeconds) parts=$Parts"
$measured = @(Get-ChildItem "$full.part*.texts" -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) })
if ($Texts) {
    [IO.File]::WriteAllLines((Join-Path $repo $Texts), [string[]]$measured, (New-Object Text.UTF8Encoding $false))
    "texts: $($measured.Count) in $Texts"
}
$holes = 0
if (-not $bad -and (-not $Languages -or $Languages -contains 'en')) {
    $english = "$full.english"
    [IO.File]::WriteAllLines($english, [string[]]@($measured | Where-Object { $_.StartsWith("en`t") }), (New-Object Text.UTF8Encoding $false))
    & python -I $Unseen $english
    $holes = $LASTEXITCODE
    Remove-Item $english -ErrorAction SilentlyContinue
    if ($holes -notin 0, 3) { "what was never measured could not be listed (exit $holes)"; $bad = $true }
}
Remove-Item "$full.part*" -ErrorAction SilentlyContinue
$all = if ($Languages) { $Languages.Count } else { @(Get-ChildItem Resources\Strings\*.json | Where-Object Name -ne 'notes.json').Count }
if (-not $bad -and $languagesRead -ne $all) { "measured $languagesRead languages, $all were asked for"; $bad = $true }
$lines += "$cuts cuts in $cutLanguages of $languagesRead languages"
[IO.File]::WriteAllLines($full, [string[]]$lines, (New-Object Text.UTF8Encoding $false))
$lines[-1]; "file: $full"
if ($bad) { exit 2 }
exit [int]($cuts -gt 0 -or $holes -eq 3)
