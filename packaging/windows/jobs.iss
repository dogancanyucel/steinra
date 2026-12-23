; Setup waits for agents' jobs (T202, G4-2). Included by Steinra.iss and by the trial Setup of
; scripts\windows\setup-jobs-test.ps1; `JobsScript` is scripts\windows\setup-jobs.ps1's path at compile time.
[Files]
Source: "{#JobsScript}"; DestName: "setup-jobs.ps1"; Flags: dontcopy

[Code]
function JobUnderWay(): Boolean;
var Code: Integer;
begin
  Result := False;
  if not DirExists(ExpandConstant('{app}\bin')) then exit;
  ExtractTemporaryFile('setup-jobs.ps1');
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
              '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{tmp}\setup-jobs.ps1') + '" -Folder "' + ExpandConstant('{app}\bin') + '"',
              '', SW_HIDE, ewWaitUntilTerminated, Code) then exit;
  Result := Code = 3;
end;

{ Before anything is closed or written. Inno Setup's own sentence for a program in use, which it has in every language it
  ships: OK looks again, Cancel ends Setup. A silent Setup (winget) ends at once with nothing changed (exit code 7) and
  is run again later. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var Said: String;
begin
  Result := '';
  while JobUnderWay() do begin
    Said := FmtMessage(SetupMessage(msgSetupAppRunningError), ['steinra run']);
    Log('an agent''s job waits or runs through Steinra');
    if SuppressibleMsgBox(Said, mbError, MB_OKCANCEL, IDCANCEL) <> IDOK then begin
      Result := Said;
      exit;
    end;
  end;
end;
