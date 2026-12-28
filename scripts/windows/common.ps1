# Shared by install.ps1, make-installer.ps1, quit.ps1, test.ps1 and build.ps1 (dot-sourced).

# The version a Windows build carries: the top "## x.y.z" of CHANGELOG.md whose section does not open with "Mac only".
# The Mac released 0.1.4 for the Mac only after 0.1.1-0.1.3 for Windows only (owner, 2026-12-13; ticket 20d8d31f): read
# as the first version line, a Setup would be named 0.1.4 beside the Mac's v0.1.4. The same rule as public.py's
# windows_version, which the README's Windows link takes.
function Get-WindowsVersion([string]$Changelog) {
    $lines = @(Get-Content -Encoding utf8 -Path $Changelog)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^## (\d+\.\d+\.\d+)') {
            $version = $Matches[1]
            if (-not ($i + 1 -lt $lines.Count -and $lines[$i + 1].StartsWith('Mac only'))) { return $version }
        }
    }
    return $null
}

# Every source a build reads. The package's file by its own path: `-Recurse` with a file's name looks for that name in every folder below, and a red
# check's copy of the package under build\ read as a source saved during the suite, whose result was thrown away with its three reds unnamed (T285).
function Get-BuildSources {
    Get-ChildItem -Recurse -File -Path Sources, Tests -ErrorAction SilentlyContinue
    Get-Item -LiteralPath Package.swift -ErrorAction SilentlyContinue
}

# A source saved while swift compiles can leave an object built from the file's older text but stamped later than the
# save, so every later build keeps the stale object (T100; 2026-12-05 the T98 tests failed against a WinStartup.o older
# in content than WinStartup.swift). Returns the sources written after $Since and stamps each now, so the next run
# compiles them again; a run that returns any is invalid.
function Test-SourcesChanged([datetime]$Since) {
    $changed = @(Get-BuildSources | Where-Object { $_.LastWriteTime -gt $Since })
    $now = Get-Date
    foreach ($file in $changed) { $file.LastWriteTime = $now }
    return $changed
}

# A file whose text changed while its date did not move forward is compiled by nobody: SwiftPM goes by dates, and
# PowerShell's Copy-Item keeps the copy's old LastWriteTime, so a red check restored that way ran the sabotaged object
# twice (T103 2026-12-05, T113 2026-12-06: the next run failed with the fix back). Compares every source with the
# sha256 and date build\source-stamps.tsv recorded at the last run, stamps now each one whose text differs but whose
# date is not later than recorded, returns them, and records the sources as they are now.
function Update-StaleStamps {
    $manifest = 'build\source-stamps.tsv'
    $known = @{}
    if (Test-Path $manifest) {
        foreach ($line in Get-Content $manifest) {
            $f = $line -split "`t"
            if ($f.Count -eq 3) { $known[$f[0]] = @{ Hash = $f[1]; Ticks = [long]$f[2] } }
        }
    }
    $root = (Get-Location).Path
    $stale = @()
    $now = Get-Date
    $rows = foreach ($file in Get-BuildSources) {
        $rel = $file.FullName.Substring($root.Length + 1)
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $file.FullName).Hash
        $was = $known[$rel]
        if ($was -and $was.Hash -ne $hash -and $file.LastWriteTime.Ticks -le $was.Ticks) {
            $file.LastWriteTime = $now
            $stale += $rel
        }
        "$rel`t$hash`t$($file.LastWriteTime.Ticks)"
    }
    New-Item -ItemType Directory -Force build | Out-Null
    [IO.File]::WriteAllLines((Join-Path $root $manifest), [string[]]$rows)
    return $stale
}

# SwiftPM on Windows makes a folder `TemporaryDirectory.XXXXXX` in the temporary folder for each manifest it reads and never takes it away: five or six for every
# build and every test run, empty or with a `.keep-directory` alone, 20,641 of them between 2026-11-21 and 2026-12-27 (T345). They take no space, but whoever walks
# that folder pays for them. What holds nothing else goes once it is an hour old: a build beside this one keeps its own. Nothing with contents is ever touched.
function Clear-SwiftLeftovers([string]$Folder = [IO.Path]::GetTempPath(), [int]$Minutes = 60) {
    $before = (Get-Date).AddMinutes(-$Minutes)
    foreach ($one in @([IO.Directory]::GetDirectories($Folder, 'TemporaryDirectory.??????'))) {
        try {
            if ([IO.Directory]::GetLastWriteTime($one) -gt $before) { continue }
            $inside = @([IO.Directory]::GetFileSystemEntries($one))
            if ($inside.Count -gt 1 -or ($inside.Count -eq 1 -and [IO.Path]::GetFileName($inside[0]) -ne '.keep-directory')) { continue }
            foreach ($keep in $inside) { [IO.File]::Delete($keep) }
            [IO.Directory]::Delete($one)  # refused when something has come into it meanwhile
        } catch { }  # somebody holds it, or it is gone: the next run looks again
    }
}

# PowerShell matches process names without case, so `Get-Process Steinra` also finds the gate's command, `~\.local\bin\steinra.exe` (T51 part 4), which an agent's job
# keeps running while it waits or runs; it has no window and is not the app. Nor is a measuring copy (State.swift
# `measuringCopy`: fit-check.ps1, lang-shots.ps1, measure.ps1) beside it: quit.ps1 waited for one to go and failed (F4).
# The gate's command where install.ps1 puts it, or beside Steinra where Setup does (`{app}\bin`, Steinra.iss): that one read as the app
# itself, so quit.ps1 waited for an agent's job to go (T202, G4-16).
function Test-GatePath([string]$Path) {
    ($Path -like (Join-Path $env:USERPROFILE '.local\bin\*')) -or ($Path -like (Join-Path $env:LOCALAPPDATA 'Programs\Steinra\bin\*'))
}

function Get-SteinraApp {
    Get-Process Steinra -ErrorAction SilentlyContinue | Where-Object { -not (Test-GatePath $_.Path) -and -not (Test-MeasuringCopy $_.Id) }
}

function Test-MeasuringCopy([int]$Id) {
    $line = (Get-CimInstance Win32_Process -Filter "ProcessId=$Id" -ErrorAction SilentlyContinue).CommandLine
    [bool]($line -match '--(measuring-copy|fit-check|paint-bench)(\s|$)')
}

# The gate's command processes running now (agents' waiting or running jobs, `steinra mcp` servers).
function Get-SteinraGate {
    Get-Process Steinra -ErrorAction SilentlyContinue | Where-Object { Test-GatePath $_.Path }
}

# True for a `steinra mcp` server: every Claude Code session keeps one running while it is open (registered for the
# user, 2026-11-28). It holds no job, so unlike a `steinra run` client it never blocks an install.
function Test-SteinraMcp([int]$ProcessId) {
    $line = (Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction SilentlyContinue).CommandLine
    [bool]($line -match '^\s*("[^"]*"|\S+)\s+mcp\s*$')
}

# A shortcut's AppUserModelID (PKEY_AppUserModel_ID) and toast activator (PKEY_AppUserModel_ToastActivatorCLSID):
# Windows lists a desktop app's toasts in the notification centre only when a Start menu shortcut carries the id the
# app sends them under (WinToast.appID; a registry-only HKCU\Software\Classes\AppUserModelId key was accepted but
# never listed, 2026-11-28), and hands a click to the class the shortcut names. Returns "<id> {<class>}" read back.
function Set-LinkAppId([string]$Path, [string]$Id, [string]$Activator) {
    if (-not ('SteinraLink.AppId' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
namespace SteinraLink {
  [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class ShellLink {}
  [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("0000010b-0000-0000-C000-000000000046")]
  interface IPersistFile { void GetClassID(out Guid c); [PreserveSig] int IsDirty();
    void Load([MarshalAs(UnmanagedType.LPWStr)] string f, uint mode); void Save([MarshalAs(UnmanagedType.LPWStr)] string f, bool remember);
    void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string f); void GetCurFile([MarshalAs(UnmanagedType.LPWStr)] out string f); }
  [StructLayout(LayoutKind.Sequential)] public struct PropertyKey { public Guid Format; public uint Id; }
  [StructLayout(LayoutKind.Explicit, Size = 24)] public class PropVariant { [FieldOffset(0)] public ushort Type; [FieldOffset(8)] public IntPtr Value; }
  [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
  interface IPropertyStore { void GetCount(out uint c); void GetAt(uint i, out PropertyKey k);
    void GetValue(ref PropertyKey k, [Out] PropVariant v); void SetValue(ref PropertyKey k, [In] PropVariant v); void Commit(); }
  public static class AppId {
    static PropertyKey Key(uint id) { var k = new PropertyKey(); k.Format = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); k.Id = id; return k; }
    public static string Set(string path, string id, string activator) {
      var link = new ShellLink(); var file = (IPersistFile)link; file.Load(path, 2);
      var store = (IPropertyStore)link;
      var idKey = Key(5); var idValue = new PropVariant(); idValue.Type = 31; idValue.Value = Marshal.StringToCoTaskMemUni(id);
      var classKey = Key(26); var classValue = new PropVariant(); classValue.Type = 72;
      classValue.Value = Marshal.AllocCoTaskMem(16); Marshal.Copy(new Guid(activator).ToByteArray(), 0, classValue.Value, 16);
      try { store.SetValue(ref idKey, idValue); store.SetValue(ref classKey, classValue); store.Commit(); }
      finally { Marshal.FreeCoTaskMem(idValue.Value); Marshal.FreeCoTaskMem(classValue.Value); }
      file.Save(path, true);
      var check = (IPropertyStore)new ShellLink(); ((IPersistFile)check).Load(path, 0);
      var readId = new PropVariant(); var k1 = Key(5); check.GetValue(ref k1, readId);
      var readClass = new PropVariant(); var k2 = Key(26); check.GetValue(ref k2, readClass);
      var bytes = new byte[16]; if (readClass.Type == 72) { Marshal.Copy(readClass.Value, bytes, 0, 16); }
      // A shortcut Setup.exe (Inno Setup) made keeps the id as VT_BSTR (8), and a write over it stays 8 (laptop,
      // 2026-12-06); Windows reads either string type, so the check does too.
      var readText = readId.Type == 31 ? Marshal.PtrToStringUni(readId.Value) : readId.Type == 8 ? Marshal.PtrToStringBSTR(readId.Value) : "";
      return readText + " {" + (readClass.Type == 72 ? new Guid(bytes).ToString().ToUpper() : "") + "}";
    }
  }
}
'@
    }
    [SteinraLink.AppId]::Set($Path, $Id, $Activator)
}
