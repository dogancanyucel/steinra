# Installs the built Steinra.exe for this Windows user (no admin): the exe and its language catalogs into
# %LOCALAPPDATA%\Programs\Steinra, and a Start menu entry that opens the main window. Windows 11 lets no program pin
# itself to the taskbar, so the last step is the user's: Start -> Steinra -> right-click -> Pin to taskbar. The pin
# keeps the entry's --show-main, and a click while Steinra runs opens the running one (one Steinra at a time).
# Steinra starts at Windows sign-in (owner, 2026-11-27) from this user's Task Scheduler task `Steinra` (T98, owner
# 2026-12-04), with --background, so only the strip appears and a copy already running shows nothing. Not the HKCU Run
# value it used before: at the 2026-12-04 23:19 sign-in Windows' Run pass started nothing (DECISIONS "T98"). Steinra's
# Open at login page turns the task off and on; a reinstall keeps that choice, and an old Run value turned off in Task
# Manager becomes a task turned off. Registering it needs no admin (measured 2026-12-04).
# The gate's command (T51 part 4) goes to ~\.local\bin\steinra.exe, the folder Claude Code's installer puts on PATH,
# so laptop agents type `steinra run ... -- <command>` as on the Mac; it is built as steinra-gate.exe because Windows'
# file names ignore case and Steinra.exe is the app.
# The Swift runtime is not copied: it comes from the Swift toolchain on this laptop's PATH. The public download is
# make-installer.ps1's Setup (T84), which carries it; the sign-in task is startup-task.ps1's for both.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\windows\install.ps1 [-Start] [-Remove] [-Anyway]
param([switch]$Start, [switch]$Remove, [switch]$Anyway)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$target = Join-Path $env:LOCALAPPDATA 'Programs\Steinra'
$entry = Join-Path ([Environment]::GetFolderPath('Programs')) 'Steinra.lnk'
# The sign-in task and the old Run value's removal (T98): startup-task.ps1, shared with the Setup.
$startupTask = Join-Path $PSScriptRoot 'startup-task.ps1'
$gate = Join-Path $env:USERPROFILE '.local\bin\steinra.exe'
# The id Windows files Steinra's toasts under (WinToast.appID); the Start menu entry and the user's taskbar pin carry it
# (Set-LinkAppId), and the app sets it on itself, so its windows still group under the pin.
$appId = 'com.dogancanyucel.steinra'
# The COM class Windows calls on a toast's click (WinToast.activatorCLSID): the Start menu entry names it, and this key
# tells Windows to start Steinra.exe for it when Steinra is not running.
$activator = '8730AE2B-F5D4-4D38-BD97-87D3BEFA7BC0'
$activatorKey = "HKCU:\Software\Classes\CLSID\{$activator}"

# A running copy holds its exe open, and quitting it is the user's: the strip's right-click menu -> Quit Steinra.
$running = Get-SteinraApp
if ($running) {
    $running | ForEach-Object { "Steinra is running: pid $($_.Id) $($_.Path)" }
    throw 'Quit Steinra first (right-click the strip''s label -> Quit Steinra), then run this again.'
}
# A waiting or running agent job holds the gate's command open; replacing it then fails, and quitting Steinra under it
# would end the wait (LESSONS 2026-11-20: install in a gap of the gate). `steinra mcp` servers hold no job and run as
# long as their Claude Code session: waiting for them blocked every install while any session was open (2026-11-28),
# so their exe is moved aside instead. -Anyway does the same for a job's client, for a fix the waiting job itself needs
# (T81, 2026-11-28: job 095 could start only under the new margin): on Windows a client outlives a quit Steinra and
# asks the next one (095 waited through several quits), so pair it with `quit.ps1 -Anyway` and -Start.
$gateProcesses = @(Get-SteinraGate)
$servers = @($gateProcesses | Where-Object { Test-SteinraMcp $_.Id })
$clients = @($gateProcesses | Where-Object { -not (Test-SteinraMcp $_.Id) })
if ($clients) {
    $clients | ForEach-Object { "an agent's job runs through the gate: pid $($_.Id)" }
    if (-not $Anyway) { throw 'Wait until `steinra status` shows running: 0 and waiting: 0, then run this again (or -Anyway).' }
    $servers += $clients
}

# A running exe cannot be replaced or deleted, but Windows lets it be renamed: a running `steinra mcp` keeps running
# from its file moved to %TEMP%; earlier leftovers are deleted once nothing runs them.
$aside = Join-Path $env:TEMP 'steinra-old-gate'
function Move-GateAside {
    Get-ChildItem $aside -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item $_.FullName -ErrorAction SilentlyContinue }
    if (-not (Test-Path $gate)) { return }
    New-Item -ItemType Directory -Force $aside | Out-Null
    Move-Item $gate (Join-Path $aside ('steinra-{0:yyyyMMdd-HHmmss}.exe' -f (Get-Date)))
}

if ($Remove) {
    if (Test-Path $entry) { Remove-Item $entry; "removed $entry" }
    if (Test-Path $target) { Remove-Item -Recurse $target; "removed $target" }
    if (Test-Path $gate) {
        Move-GateAside
        Get-ChildItem $aside | ForEach-Object { Remove-Item $_.FullName -ErrorAction SilentlyContinue }
        "removed $gate"
    }
    if ($servers) { "$($servers.Count) Claude Code session(s) run steinra mcp from %TEMP%\steinra-old-gate until they restart" }
    & $startupTask -Remove
    if (Test-Path $activatorKey) { Remove-Item -Recurse $activatorKey; "removed $activatorKey" }
    'Steinra''s own settings in %LOCALAPPDATA%\Steinra are kept.'
    exit 0
}

$built = Join-Path $repo '.build\out\Products\Release-windows-x86_64\Steinra.exe'
$builtGate = Join-Path $repo '.build\out\Products\Release-windows-x86_64\steinra-gate.exe'
foreach ($b in $built, $builtGate) {
    if (-not (Test-Path $b)) { throw "No release build: run swift build -c release first (builds Steinra and steinra-gate; $b)" }
}
# Parity gate build -> install (T80): the exe must carry every image of the Mac's icon. SwiftPM does not relink when
# only Steinra.res changed, and such an exe shows the old icon (2026-11-27).
$latin = [Text.Encoding]::GetEncoding(28591)  # one char per byte, so IndexOf finds byte runs
$ico = [IO.File]::ReadAllBytes((Join-Path $repo 'Resources\AppIcon.ico'))
$exeText = $latin.GetString([IO.File]::ReadAllBytes($built))
for ($n = 0; $n -lt [BitConverter]::ToUInt16($ico, 4); $n++) {
    $size = [BitConverter]::ToInt32($ico, 6 + 16 * $n + 8); $offset = [BitConverter]::ToInt32($ico, 6 + 16 * $n + 12)
    if ($exeText.IndexOf($latin.GetString($ico, $offset, $size), [StringComparison]::Ordinal) -lt 0) {
        throw "the built exe lacks icon image $n of Resources\AppIcon.ico: run scripts\windows\make-icon.ps1, then swift build -c release --product Steinra"
    }
}
New-Item -ItemType Directory -Force (Join-Path $target 'Strings') | Out-Null
# SwiftPM builds release with -g, and on Windows the DWARF sections stay inside the exe: Steinra.exe 10.42 MB and
# steinra-gate.exe 6.75 MB, 3.30 MB and 2.30 MB without them (measured 2026-11-28, against the 10 MB budget). The
# installed copies leave them out; the build folder keeps them for debugging. Resources (the icon) are not touched.
$strip = Get-Command llvm-strip -ErrorAction SilentlyContinue
function Copy-Program([string]$from, [string]$to) {
    if (-not $strip) { Copy-Item $from $to -Force; "WARNING: llvm-strip not on PATH - $to keeps its debug sections"; return }
    & $strip.Source --strip-debug $from -o $to
    if ($LASTEXITCODE -ne 0) { throw "llvm-strip failed on $from" }
}
Copy-Program $built (Join-Path $target 'Steinra.exe')
New-Item -ItemType Directory -Force (Split-Path $gate) | Out-Null
Move-GateAside
Copy-Program $builtGate $gate
if ($servers) { "$($servers.Count) gate process(es) (steinra mcp, -Anyway job clients) keep the old steinra.exe until they end" }
# Catalogs.folder() reads `Strings` beside the exe; a language that was removed from the repository goes here too.
# notes.json, the translators' notes, is never read at run time and stays out.
Remove-Item (Join-Path $target 'Strings\*.json') -ErrorAction SilentlyContinue
Copy-Item (Join-Path $repo 'Resources\Strings\*.json') (Join-Path $target 'Strings') -Exclude 'notes.json'
# The rail's version line (AppVersion(lines:)): the Mac's two Info.plist keys from bundle.sh's own sources, the
# CHANGELOG's top version and the commit count - as build.ps1 wrote it down for this exe, else HEAD's now.
$version = Get-WindowsVersion (Join-Path $repo 'CHANGELOG.md')
$numbered = Join-Path (Split-Path $built) 'build-number.txt'
$build = if ((Test-Path $numbered) -and (Get-Item $numbered).LastWriteTime -ge (Get-Item $built).LastWriteTime) {
    (Get-Content $numbered -TotalCount 1).Trim()
} else { git -C $repo rev-list --count HEAD }
if (-not $version -or -not $build) { throw "no version in CHANGELOG.md or no commit count: '$version' '$build'" }
Set-Content -Path (Join-Path $target 'version.txt') -Encoding ascii -Value "CFBundleShortVersionString=$version", "CFBundleVersion=$build"

$exe = Join-Path $target 'Steinra.exe'
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($entry)
$link.TargetPath = $exe
$link.Arguments = '--show-main'
$link.WorkingDirectory = $target
$link.IconLocation = "$exe,0"
$link.Description = 'Steinra'
$link.Save()
New-Item -Path "$activatorKey\LocalServer32" -Force | Out-Null
Set-Item -Path "$activatorKey\LocalServer32" -Value "`"$exe`""
$linkId = Set-LinkAppId $entry $appId $activator
if ($linkId -ne "$appId {$activator}") { throw "the Start menu entry's app id reads '$linkId', not $appId : Windows would not list Steinra's notifications" }
$atSignIn = & $startupTask -Exe $exe

# A new icon (T80) reaches Explorer's folders once Explorer hears the exe changed, but the taskbar keeps a pin's old
# icon until the pin's own shortcut changes (seen 2026-11-27: the heartbeat stayed until the pin was saved again). The
# user's pin is saved again with its own values, then Explorer is told.
Add-Type -Namespace SteinraInstall -Name Shell -MemberDefinition '[DllImport("shell32.dll", CharSet=CharSet.Unicode)] public static extern void SHChangeNotify(int e, uint f, string a, System.IntPtr b);'
# The Start menu entry too: Windows' app list keeps the old entry's properties until told, and a toast's click reached
# the activator only after this (2026-11-29).
$changed = @($exe, $entry)
$pin = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Steinra.lnk'
if (Test-Path $pin) {
    $pinned = $shell.CreateShortcut($pin)
    if ($pinned.TargetPath -eq $exe) { $pinned.IconLocation = "$exe,0"; $pinned.Save(); [void](Set-LinkAppId $pin $appId $activator); $changed += $pin }
}
foreach ($path in $changed) { [SteinraInstall.Shell]::SHChangeNotify(0x2000, 0x5, $path, [IntPtr]::Zero) }  # SHCNE_UPDATEITEM, SHCNF_PATHW
[SteinraInstall.Shell]::SHChangeNotify(0x08000000, 0x1000, $null, [IntPtr]::Zero)  # SHCNE_ASSOCCHANGED, SHCNF_FLUSH

$runtime = ([Environment]::GetEnvironmentVariable('Path', 'User') + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')).Split(';') |
    Where-Object { $_ -and (Test-Path (Join-Path $_ 'swiftCore.dll')) } | Select-Object -First 1
"installed $exe ($((Get-Item $exe).Length) bytes, $((Get-ChildItem (Join-Path $target 'Strings')).Count) catalogs)"
"Start menu entry $entry"
$onPath = ([Environment]::GetEnvironmentVariable('Path', 'User') + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')).Split(';') |
    Where-Object { $_ -and ((Resolve-Path $_ -ErrorAction SilentlyContinue).Path -eq (Split-Path $gate)) }
"gate command $gate ($((Get-Item $gate).Length) bytes)" + $(if ($onPath) { ', on PATH' } else { ' - WARNING: its folder is not on PATH, agents must give the full path' })
$atSignIn
"notifications as: $linkId (the Start menu entry's app id)"
"icons refreshed: $($changed -join ', ')"
if ($runtime) { "Swift runtime on PATH: $runtime" } else { 'WARNING: no swiftCore.dll on PATH - Steinra will not start outside a Swift toolchain' }
if ($Start) {
    # Started by Explorer, as a click on the pin would start it (its environment, not this shell's).
    Start-Process explorer.exe -ArgumentList "`"$entry`""
    'started through the Start menu entry'
    # How soon it answers its agents (T262: 16 s and more, once): the gate's first state, counted from the process's own start.
    $state = Join-Path $env:LOCALAPPDATA 'Steinra\gate\state.json'
    $limit = (Get-Date).AddSeconds(60)
    $answered = $null
    while ($null -eq $answered -and (Get-Date) -lt $limit) {
        Start-Sleep -Milliseconds 100
        $app = Get-Process Steinra -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Select-Object -First 1
        $written = (Get-Item $state -ErrorAction SilentlyContinue).LastWriteTime
        if ($app -and $written -gt $app.StartTime) { $answered = ($written - $app.StartTime).TotalSeconds }
    }
    if ($null -eq $answered) { 'WARNING: `steinra status` got no answer from it within 60 s' }
    else { "answers its agents $($answered.ToString('0.0', [cultureinfo]::InvariantCulture)) s after its start" + $(if ($answered -gt 10) { ' - WARNING: more than 10 s (T262)' }) }
}
