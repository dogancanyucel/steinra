# Builds Steinra's Windows download (T84, DECISIONS "T84"): dist\Steinra-<version>-Setup.exe, an Inno Setup installer
# (packaging\windows\Steinra.iss) for GitHub Releases. Run after scripts\windows\build.ps1, from a clean tree: the
# version line inside is the CHANGELOG's top version and the commit count, as install.ps1 writes it.
# It stages what the installed Steinra needs and nothing more:
# - Steinra.exe and steinra-gate.exe without their DWARF sections (llvm-strip, as install.ps1);
# - the Swift runtime DLLs the two programs load, followed through their imports from the toolchain's runtime folder
#   (laptop 2026-12-05: 18 of the folder's 35, 57 MB, _FoundationICU 36 MB of it - Foundation needs ICU);
# - the language catalogs, version.txt, startup-task.ps1.
# Budget (owner 2026-12-05): about 20 MB to download; the script stops above $budgetMB.
# Needs Inno Setup 6 (winget JRSoftware.InnoSetup, per user). The Setup is not signed: SmartScreen names an unknown
# publisher until the owner buys a code-signing certificate (DECISIONS 2026-11-29, T84).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\make-installer.ps1 [-Draft]
# -Draft builds from a changed tree to try the Setup, into build\draft; never upload one: its version line names the last commit.
param([switch]$Draft)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$budgetMB = 22
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$products = Join-Path $repo '.build\out\Products\Release-windows-x86_64'
$stage = Join-Path $repo 'build\installer'
# A draft bears the release's name and once took the place of a tried release in dist (2026-12-28, 0.1.11).
$out = Join-Path $repo $(if ($Draft) { 'build\draft' } else { 'dist' })
$iss = Join-Path $repo 'packaging\windows\Steinra.iss'

$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
          "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 is not installed: winget install --id JRSoftware.InnoSetup --exact --scope user' }
$strip = Get-Command llvm-strip -ErrorAction SilentlyContinue
$objdump = Get-Command llvm-objdump -ErrorAction SilentlyContinue
if (-not $strip -or -not $objdump) { throw 'llvm-strip and llvm-objdump come with the Swift toolchain: put its usr\bin on PATH' }
$paths = ([Environment]::GetEnvironmentVariable('Path', 'User') + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')).Split(';')
$runtime = $paths | Where-Object { $_ -and (Test-Path (Join-Path $_ 'swiftCore.dll')) } | Select-Object -First 1
if (-not $runtime) { throw 'no swiftCore.dll on PATH: the Swift runtime the build links is not installed' }
foreach ($p in 'Steinra.exe', 'steinra-gate.exe') {
    if (-not (Test-Path (Join-Path $products $p))) { throw "no release build of ${p}: run scripts\windows\build.ps1 first" }
}
$dirty = git -C $repo status --porcelain --untracked-files=no
if ($dirty -and $Draft) { "DRAFT: built from a changed tree - not for a release" }
elseif ($dirty) { throw "commit first: the version names the commit count, and these are changed:`n$($dirty -join "`n")" }
$version = Get-WindowsVersion (Join-Path $repo 'CHANGELOG.md')
$build = (git -C $repo rev-list --count HEAD)
if (-not $version -or -not $build) { throw "no version in CHANGELOG.md or no commit count: '$version' '$build'" }

Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force (Join-Path $stage 'runtime'), (Join-Path $stage 'Strings'), $out | Out-Null
foreach ($p in 'Steinra.exe', 'steinra-gate.exe') {
    & $strip.Source --strip-debug (Join-Path $products $p) -o (Join-Path $stage $p)
    if ($LASTEXITCODE -ne 0) { throw "llvm-strip failed on ${p}" }
}

# Every DLL of the runtime folder the programs load, and the ones those load; Windows' own (kernel32 and the like)
# are not in that folder and stay out.
$needed = @{}
$queue = [Collections.Generic.Queue[string]]::new()
foreach ($p in 'Steinra.exe', 'steinra-gate.exe') { $queue.Enqueue((Join-Path $stage $p)) }
while ($queue.Count) {
    $file = $queue.Dequeue()
    $imports = & $objdump.Source -p $file | Select-String 'DLL Name: (.+)$' | ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() }
    foreach ($dll in $imports) {
        $from = Join-Path $runtime $dll
        if ((Test-Path $from) -and -not $needed.ContainsKey($dll.ToLower())) { $needed[$dll.ToLower()] = $from; $queue.Enqueue($from) }
    }
}
if (-not $needed.ContainsKey('swiftcore.dll') -or -not $needed.ContainsKey('foundation.dll')) { throw "the import walk missed the runtime: $($needed.Keys -join ', ')" }
$needed.Values | ForEach-Object { Copy-Item $_ (Join-Path $stage 'runtime') }
# The languages without what only the Mac says (strings.py windows), and no notes.json: the translators' notes, which nothing reads at run time (83 kB).
& python -I (Join-Path $repo 'scripts\strings.py') windows (Join-Path $stage 'Strings')
if ($LASTEXITCODE -ne 0) { throw 'strings.py windows failed: a Python 3 that is not the Store''s has to be on PATH' }
# AppVersion(lines:) reads these two keys (ThisAppTests ties this line, as install.ps1's).
Set-Content -Path (Join-Path $stage 'version.txt') -Encoding ascii -Value "CFBundleShortVersionString=$version", "CFBundleVersion=$build"
# A released copy updates itself (WinUpdate.releaseLine); a draft and install.ps1's copy have no such line and do not.
if (-not $Draft) { Add-Content -Path (Join-Path $stage 'version.txt') -Encoding ascii -Value 'SteinraRelease=1' }
Copy-Item (Join-Path $PSScriptRoot 'startup-task.ps1') $stage

$staged = (Get-ChildItem $stage -Recurse -File | Measure-Object Length -Sum).Sum
# The wizard's own pictures (Steinra.iss WizardImageFile): built into Setup.exe, never installed; drawn after the count.
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'make-wizard-images.ps1') -Out (Join-Path $stage 'wizard') | Out-Null
if ($LASTEXITCODE -ne 0) { throw "make-wizard-images.ps1 failed ($LASTEXITCODE)" }
& $iscc /Q "/DVersion=$version" "/DBuild=$build" "/DStage=$stage" "/DRepo=$repo" "/DOutDir=$out" $iss
if ($LASTEXITCODE -ne 0) { throw "ISCC failed ($LASTEXITCODE)" }
$setup = Join-Path $out "Steinra-$version-Setup.exe"
$mb = (Get-Item $setup).Length / 1MB
"staged {0:N1} MB: 2 programs, {1} runtime DLLs, {2} languages" -f ($staged / 1MB), $needed.Count, (Get-ChildItem (Join-Path $stage 'Strings')).Count
"setup $setup {0:N2} MB (budget $budgetMB MB), version $version ($build)" -f $mb
"sha256 $((Get-FileHash $setup -Algorithm SHA256).Hash)"
if ($mb -gt $budgetMB) { throw "the Setup is {0:N2} MB, over the $budgetMB MB budget" -f $mb }
