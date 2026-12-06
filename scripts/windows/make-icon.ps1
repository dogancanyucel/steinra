# Compiles Steinra's Windows icon resource: Resources/windows/Steinra.rc names the Mac's Resources/AppIcon.ico (drawn
# with the .icns by scripts/make-icon.swift on the Mac, 16-256 px; never redrawn or converted here), and rc.exe makes
# Steinra.res, which Package.swift links into Steinra.exe, so Explorer, the Start menu, a taskbar pin and the windows
# show it. Run again after AppIcon.ico changes (WindowsIconTests fails until then); the .res is committed, so a build
# needs no Windows SDK.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\make-icon.ps1
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$out = Join-Path $repo 'Resources\windows'
$rc = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin\*\x64\rc.exe' | Sort-Object FullName | Select-Object -Last 1
if (-not $rc) { throw 'rc.exe not found: install the Windows SDK' }
Push-Location $out
try {
    & $rc.FullName /nologo /fo Steinra.res Steinra.rc
    if ($LASTEXITCODE -ne 0) { throw "rc.exe failed: $LASTEXITCODE" }
} finally {
    Pop-Location
}
Get-Item (Join-Path $repo 'Resources\AppIcon.ico'), (Join-Path $out 'Steinra.res') | ForEach-Object { "$($_.Name) $($_.Length) bytes" }
# SwiftPM does not know the .res is an input (it reaches the linker as a flag), so a build after a new icon kept the
# old exe (2026-11-27: same 7,941,120 bytes, old S inside). Removing the built exes makes the next build link again;
# install.ps1 refuses an exe that lacks the icon.
Get-ChildItem (Join-Path $repo '.build\out\Products\*\Steinra.exe') -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item $_.FullName; "removed $($_.FullName): the next swift build links the new icon"
}
