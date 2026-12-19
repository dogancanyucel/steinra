# Texts wider than their room on every main-window page in every language at the 820 pt minimum (T185, FitCheck.swift).
# Waits for a gap in the gate, quits the owner's Steinra (one Steinra at a time), runs the built copy with
# --fit-check, then starts the installed Steinra again. Prints the last line (the counts) and the file's path.
# -Exe: the copy to check (default: the release build). Exit: 0 nothing cut, 1 cuts listed, 2 could not run.
param([string]$Out = 'build\fit-check.tsv', [string]$Exe = '.build\out\Products\Release-windows-x86_64\Steinra.exe',
      [int]$TimeoutSeconds = 900)
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo
if (-not (Test-Path $Exe)) { "no build at $Exe"; exit 2 }
while ($true) {
    $s = (steinra status) -join "`n"
    if ($s -match 'running: 0' -and $s -match 'waiting: 0') { break }
    "$(Get-Date -Format HH:mm:ss) jobs busy"
    Start-Sleep 30
}
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\quit.ps1
if ($LASTEXITCODE -ne 0) { "quit refused"; exit 2 }
Remove-Item $Out -ErrorAction SilentlyContinue
$full = Join-Path $repo $Out
$started = Get-Date
$p = Start-Process -FilePath $Exe -ArgumentList '--show-main', '--fit-check', "`"$full`"" -PassThru
if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { Stop-Process -Id $p.Id -Force; "timed out after $TimeoutSeconds s" }
$code = $p.ExitCode
"fit-check exit=$code seconds=$([int]((Get-Date) - $started).TotalSeconds)"
schtasks /run /tn Steinra | Out-Null
if (Test-Path $full) { Get-Content $full -Tail 1; "file: $full" } else { "no result file"; exit 2 }
exit $code
