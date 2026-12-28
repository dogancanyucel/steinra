; Steinra's Windows download (T84; owner 2026-11-29: GitHub Releases only, no Store; owner 2026-12-05: about 20 MB,
; an Inno Setup installer - DECISIONS "T84"). Built only by scripts\windows\make-installer.ps1, which stages the files and
; passes Version, Build, Stage, Repo and OutDir. Installs for this user, no admin, into the folder install.ps1 uses, and
; does what install.ps1 does: the Start menu entry with the toast ids, the toast activator's class, the sign-in task
; (startup-task.ps1, shared), the gate's command on this user's PATH. The Swift runtime the build links goes beside
; Steinra.exe, and the gate's folder gets a hard link to each DLL (laptop 2026-12-05: copies made the install 137 MB).
#ifndef Version
  #error Run scripts\windows\make-installer.ps1, which defines Version, Build, Stage, Repo and OutDir
#endif

; WinToast.appID and WinToast.activatorCLSID (WinToastTests ties them to these lines, as to install.ps1's).
#define AppID "com.dogancanyucel.steinra"
#define Activator "8730AE2B-F5D4-4D38-BD97-87D3BEFA7BC0"

[Setup]
; Fixed for every version: Windows keeps one Steinra entry under Installed apps and an upgrade replaces it.
AppId={{D65521F3-10C8-4639-A295-D198ED1FAF4D}
AppName=Steinra
AppVersion={#Version}
AppVerName=Steinra {#Version}
VersionInfoVersion={#Version}.{#Build}
; ThisApp.maker, as the Mac's copyright line has it (the file is UTF-8 with its BOM, which Inno Setup reads).
AppPublisher=Stonefold Studio — Doğancan Yücel
AppPublisherURL=https://stonefold.studio
AppSupportURL=https://github.com/dogancanyucel/steinra/issues
AppUpdatesURL=https://github.com/dogancanyucel/steinra/releases
DefaultDirName={localappdata}\Programs\Steinra
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Windows 10 20H1: the oldest the Swift runtime and Steinra's manifest are tried on.
MinVersion=10.0.19041
OutputDir={#OutDir}
OutputBaseFilename=Steinra-{#Version}-Setup
SetupIconFile={#Repo}\Resources\AppIcon.ico
UninstallDisplayIcon={app}\Steinra.exe
UninstallDisplayName=Steinra
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
; Steinra's own mark in place of Inno's stock art, at 100 / 150 / 200 % (scripts\windows\make-wizard-images.ps1).
WizardImageFile={#Stage}\wizard\wizard-large-100.bmp,{#Stage}\wizard\wizard-large-150.bmp,{#Stage}\wizard\wizard-large-200.bmp
WizardSmallImageFile={#Stage}\wizard\wizard-small-100.bmp,{#Stage}\wizard\wizard-small-150.bmp,{#Stage}\wizard\wizard-small-200.bmp
; A running Steinra (and an agent's `steinra mcp`) holds its files: Windows' Restart Manager closes it; [Run] starts Steinra
; again. A job's `steinra run` is never closed: jobs.iss stops Setup first.
CloseApplications=yes
RestartApplications=no
ChangesEnvironment=yes
ShowLanguageDialog=auto
LanguageDetectionMethod=uilanguage

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
; Every language Inno Setup ships, so its screens follow Windows' own language where it can.
#define LangHandle FindFirst(CompilerPath + "Languages\*.isl", 0)
#define LangResult LangHandle
#sub AddLanguage
  #define LangFile FindGetFileName(LangHandle)
Name: "{#LowerCase(RemoveFileExt(LangFile))}"; MessagesFile: "compiler:Languages\{#LangFile}"
#endsub
#if LangHandle
  #for {0; LangResult; LangResult = FindNext(LangHandle)} AddLanguage
  #expr FindClose(LangHandle)
#endif

[InstallDelete]
; A language removed from Steinra goes from the folder too. The gate's DLL links go before the DLLs are replaced: a
; link would keep the old file's bytes (CurStepChanged makes them again).
Type: files; Name: "{app}\Strings\*.json"
Type: files; Name: "{app}\bin\*.dll"

[Files]
Source: "{#Stage}\Steinra.exe"; DestDir: "{app}"; Flags: ignoreversion
; The gate's command for AI agents (`steinra run`, `steinra mcp`): its own folder, as Windows' names ignore case and
; Steinra.exe is the app; Windows looks for its DLLs in that folder, where CurStepChanged links them.
; Right behind Steinra.exe, whose code it shares: the packer looks back 64 MB, and behind the DLLs the shared code was
; packed twice (T367, 2026-12-28: 23,030,837 bytes, here 21,903,857).
Source: "{#Stage}\steinra-gate.exe"; DestDir: "{app}\bin"; DestName: "steinra.exe"; Flags: ignoreversion
Source: "{#Stage}\runtime\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Stage}\version.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Stage}\Strings\*.json"; DestDir: "{app}\Strings"; Flags: ignoreversion
Source: "{#Stage}\startup-task.ps1"; DestDir: "{app}\setup"; Flags: ignoreversion
Source: "{#Repo}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Steinra"; Filename: "{app}\Steinra.exe"; Parameters: "--show-main"; WorkingDir: "{app}"; \
  IconFilename: "{app}\Steinra.exe"; Comment: "Steinra"; AppUserModelID: "{#AppID}"; \
  AppUserModelToastActivatorCLSID: "{#Activator}"

[Registry]
; The class Windows calls on a toast's click starts Steinra when it is not running.
Root: HKCU; Subkey: "Software\Classes\CLSID\{{{#Activator}}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\CLSID\{{{#Activator}}\LocalServer32"; ValueType: string; ValueName: ""; \
  ValueData: """{app}\Steinra.exe"""
Root: HKCU; Subkey: "Environment"; ValueType: expandsz; ValueName: "Path"; ValueData: "{olddata};{app}\bin"; \
  Check: NeedsPath(ExpandConstant('{app}\bin'))

; An agent's job running through {app}\bin\steinra.exe stops Setup before anything is closed (T202, G4-2).
#define public JobsScript = Repo + "\scripts\windows\setup-jobs.ps1"
#include "jobs.iss"

[Run]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; \
  Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\setup\startup-task.ps1"" -Exe ""{app}\Steinra.exe"""; \
  Flags: runhidden waituntilterminated
Filename: "{app}\Steinra.exe"; Parameters: "--show-main"; Description: "{cm:LaunchProgram,Steinra}"; \
  Flags: nowait postinstall skipifsilent
; A silent install (winget install / upgrade) has no finish page to start Steinra from, and its Restart Manager step
; closed a running one: start the strip as sign-in does, or it stays gone until the next sign-in (owner, 2026-12-06, T122).
Filename: "{app}\Steinra.exe"; Parameters: "--background"; WorkingDir: "{app}"; Flags: nowait; Check: WizardSilent

[UninstallRun]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; \
  Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\setup\startup-task.ps1"" -Remove"; \
  Flags: runhidden waituntilterminated; RunOnceId: "SteinraSignInTask"

[UninstallDelete]
; The links Setup made, not files it installed: Inno Setup removes only those itself.
Type: files; Name: "{app}\bin\*.dll"

[Code]
function CreateHardLink(lpFileName, lpExistingFileName: string; lpSecurityAttributes: Integer): Boolean;
  external 'CreateHardLinkW@kernel32.dll stdcall';

{ The gate's folder gets a link to each runtime DLL beside Steinra.exe; a link that cannot be made (a file system
  without links) becomes a copy. }
procedure CurStepChanged(CurStep: TSetupStep);
var Find: TFindRec; Source, Target: string;
begin
  if CurStep <> ssPostInstall then exit;
  if FindFirst(ExpandConstant('{app}\*.dll'), Find) then
  try
    repeat
      Source := ExpandConstant('{app}\') + Find.Name;
      Target := ExpandConstant('{app}\bin\') + Find.Name;
      DeleteFile(Target);
      if not CreateHardLink(Target, Source, 0) then
        if not FileCopy(Source, Target, False) then Log('could not link or copy ' + Find.Name);
    until not FindNext(Find);
  finally
    FindClose(Find);
  end;
end;

{ The user's PATH holds the gate's folder once; uninstalling takes it out again, leaving every other entry. }
function NeedsPath(Folder: string): Boolean;
var Path: string;
begin
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Path) then begin Result := True; exit; end;
  Result := Pos(';' + Uppercase(Folder) + ';', ';' + Uppercase(Path) + ';') = 0;
end;

{ A running Steinra holds Steinra.exe and its catalogs: the uninstaller left them, and Steinra running (laptop
  2026-12-05). Restart Manager closes it for Setup only, so the uninstaller asks it to quit as quit.ps1 does - WM_CLOSE
  (16) on its strip window - with 2, which Strip.swift reads as the owner's quit: the gate's waits end instead of
  opening Steinra again. Up to 10 s, then one more for the process to end after its window. }
function InitializeUninstall(): Boolean;
var Strip: HWND; I: Integer;
begin
  Result := True;
  Strip := FindWindowByClassName('SteinraStrip');
  if Strip = 0 then exit;
  PostMessage(Strip, 16, 2, 0);
  I := 0;
  while (FindWindowByClassName('SteinraStrip') <> 0) and (I < 100) do begin Sleep(100); I := I + 1; end;
  Sleep(1000);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var Path, Folder: string; P: Integer;
begin
  if CurUninstallStep <> usPostUninstall then exit;
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Path) then exit;
  Folder := ExpandConstant('{app}\bin');
  P := Pos(';' + Uppercase(Folder) + ';', ';' + Uppercase(Path) + ';');
  if P = 0 then exit;
  { P counts in ';' + Path: the folder starts at P in Path. Its separator goes with it: the one before, or the one
    after when it comes first. }
  if P = 1 then Delete(Path, 1, Length(Folder) + 1) else Delete(Path, P - 1, Length(Folder) + 1);
  RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Path);
end;
