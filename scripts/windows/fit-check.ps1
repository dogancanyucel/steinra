# Texts wider than their room on every main-window page in every language at the 820 pt minimum (T185, FitCheck.swift).
# Runs the built copy with --fit-check beside the owner's Steinra: a measuring copy takes no one-Steinra claim, wakes
# no job and writes nothing (main.swift `measuringCopy`), so his Steinra keeps serving agents' jobs. It once quit his
# for five minutes, and a Cairn job that came then could not open Steinra (2026-12-20). Prints the last line (the
# counts) and the file's path. -Exe: the copy to check (default: the release build). -Parts: how many copies share the
# languages side by side; one took 674 s and, on a warm laptop, passed its 900 s with no result (2026-12-22). A part
# without a result, or languages that do not add up to the catalogs, is no pass. Exit: 0 nothing cut, 1 cuts listed, 2
# could not run.
param([string]$Out = 'build\fit-check.tsv', [string]$Exe = '.build\out\Products\Release-windows-x86_64\Steinra.exe',
      [int]$TimeoutSeconds = 900, [ValidateRange(1, 12)][int]$Parts = 6)
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
if (-not (Test-Path $Exe)) { "no build at $Exe"; exit 2 }
$full = Join-Path $repo $Out
Remove-Item $full, "$full.part*" -ErrorAction SilentlyContinue
$started = Get-Date
$copies = 1..$Parts | ForEach-Object {
    $file = "$full.part$_"
    $p = Start-Process -FilePath $Exe -ArgumentList '--show-main', '--fit-check', "`"$file`"", '--fit-part', "$_/$Parts" -PassThru
    $null = $p.Handle  # kept open, or Windows PowerShell gives no exit code
    [pscustomobject]@{ n = $_; file = $file; process = $p }
}
$lines = @(); $cuts = 0; $cutLanguages = 0; $languages = 0; $bad = $false
foreach ($c in $copies) {
    $left = [math]::Max(0, $TimeoutSeconds - ((Get-Date) - $started).TotalSeconds)
    if (-not $c.process.WaitForExit([int]($left * 1000))) {
        Stop-Process -Id $c.process.Id -Force -Confirm:$false; "part $($c.n) timed out after $TimeoutSeconds s"; $bad = $true; continue
    }
    $read = @(if (Test-Path $c.file) { Get-Content $c.file -Encoding UTF8 })  # @() outside: one line alone came back as text
    if ($c.process.ExitCode -notin 0, 1 -or -not $read -or $read[-1] -notmatch '^(\d+) cuts in (\d+) of (\d+) languages$') {
        "part $($c.n) gave no result (exit $($c.process.ExitCode))"; $bad = $true; continue
    }
    $cuts += [int]$Matches[1]; $cutLanguages += [int]$Matches[2]; $languages += [int]$Matches[3]
    $lines += @($read | Select-Object -SkipLast 1)
}
"fit-check seconds=$([int]((Get-Date) - $started).TotalSeconds) parts=$Parts"
Remove-Item "$full.part*" -ErrorAction SilentlyContinue
$all = @(Get-ChildItem Resources\Strings\*.json | Where-Object Name -ne 'notes.json').Count
if (-not $bad -and $languages -ne $all) { "measured $languages languages, the catalogs are $all"; $bad = $true }
$lines += "$cuts cuts in $cutLanguages of $languages languages"
[IO.File]::WriteAllLines($full, [string[]]$lines, (New-Object Text.UTF8Encoding $false))
$lines[-1]; "file: $full"
if ($bad) { exit 2 }
exit [int]($cuts -gt 0)
