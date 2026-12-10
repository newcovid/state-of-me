#ifndef AppVersion
  #define VersionFile FileOpen("..\..\VERSION")
  #define AppVersion Trim(FileRead(VersionFile))
  #expr FileClose(VersionFile)
#endif

#ifndef RepoRoot
  #define RepoRoot "..\.."
#endif

#ifndef BuildDir
  #define BuildDir RepoRoot + "\clients\flutter\build\windows\x64\runner\Release"
#endif

#ifndef OutputDir
  #define OutputDir RepoRoot + "\dist"
#endif

[Setup]
AppId={{7A4E4B9E-6C91-4E53-9D1C-3E8A58F4B2C1}
AppName=State of Me
AppVersion={#AppVersion}
AppVerName=State of Me {#AppVersion}
AppPublisher=State of Me
AppPublisherURL=https://github.com/newcovid/state-of-me
AppSupportURL=https://github.com/newcovid/state-of-me
AppUpdatesURL=https://github.com/newcovid/state-of-me/releases
AppMutex=Local\StateOfMe.Desktop
DefaultDirName={localappdata}\StateOfMe\app
DefaultGroupName=State of Me
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=commandline
CloseApplications=yes
CloseApplicationsFilter=*.exe
RestartApplications=no
UsePreviousAppDir=yes
SetupIconFile={#RepoRoot}\assets\icons\state-of-me.ico
UninstallDisplayIcon={app}\StateOfMe.exe
UninstallDisplayName=State of Me
OutputDir={#OutputDir}
OutputBaseFilename=StateOfMe-Setup-v{#AppVersion}-win-x64
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "autostart"; Description: "Launch State of Me automatically on Windows sign-in"; GroupDescription: "Startup options:"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#RepoRoot}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\State of Me"; Filename: "{app}\StateOfMe.exe"; WorkingDir: "{app}"; IconFilename: "{app}\assets\icons\state-of-me.ico"
Name: "{userdesktop}\State of Me"; Filename: "{app}\StateOfMe.exe"; WorkingDir: "{app}"; IconFilename: "{app}\assets\icons\state-of-me.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\StateOfMe.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,State of Me}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\StateOfMe.exe"; WorkingDir: "{app}"; Flags: nowait; Check: ShouldRelaunchAfterSilent

[Code]
const
  RunSubkey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  RunValueName = 'StateOfMe';

procedure TerminateRunningProcesses();
var
  ResultCode: Integer;
begin
  Exec('taskkill.exe', '/IM StateOfMe.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(500);
  Exec('taskkill.exe', '/F /IM StateOfMe.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('taskkill.exe', '/F /IM StateOfMe.Worker.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(300);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  TerminateRunningProcesses();
  Result := '';
end;

function ShouldRelaunchAfterSilent(): Boolean;
begin
  Result := WizardSilent and (Pos('/RELAUNCH', Uppercase(GetCmdTail)) > 0);
end;

function SettingsHasAutoStart(): Boolean;
var
  SettingsPath: String;
  RawText: AnsiString;
  Normalized: String;
begin
  Result := False;
  SettingsPath := ExpandConstant('{localappdata}\StateOfMe\settings.json');
  if not FileExists(SettingsPath) then
    Exit;
  if LoadStringFromFile(SettingsPath, RawText) then
  begin
    Normalized := Lowercase(String(RawText));
    StringChangeEx(Normalized, ' ', '', True);
    StringChangeEx(Normalized, #9, '', True);
    StringChangeEx(Normalized, #13, '', True);
    StringChangeEx(Normalized, #10, '', True);
    Result := Pos('"autostart":true', Normalized) > 0;
  end;
end;

function SettingsHasAutoStartSilent(): Boolean;
var
  SettingsPath: String;
  RawText: AnsiString;
  Normalized: String;
begin
  Result := False;
  SettingsPath := ExpandConstant('{localappdata}\StateOfMe\settings.json');
  if not FileExists(SettingsPath) then
    Exit;
  if LoadStringFromFile(SettingsPath, RawText) then
  begin
    Normalized := Lowercase(String(RawText));
    StringChangeEx(Normalized, ' ', '', True);
    StringChangeEx(Normalized, #9, '', True);
    StringChangeEx(Normalized, #13, '', True);
    StringChangeEx(Normalized, #10, '', True);
    Result := Pos('"autostartsilent":true', Normalized) > 0;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ExeTarget: String;
  ExistingRun: String;
  HasExistingRun: Boolean;
  UseSilent: Boolean;
begin
  if CurStep = ssPostInstall then
  begin
    ExistingRun := '';
    HasExistingRun := RegQueryStringValue(HKEY_CURRENT_USER, RunSubkey, RunValueName, ExistingRun);
    if WizardIsTaskSelected('autostart') or HasExistingRun or SettingsHasAutoStart() then
    begin
      UseSilent := SettingsHasAutoStartSilent() or (Pos('--silent', Lowercase(ExistingRun)) > 0);
      ExeTarget := '"' + ExpandConstant('{app}\StateOfMe.exe') + '"';
      if UseSilent then
        ExeTarget := ExeTarget + ' --silent';
      RegWriteStringValue(HKEY_CURRENT_USER, RunSubkey, RunValueName, ExeTarget);
    end;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    TerminateRunningProcesses();
  end
  else if CurUninstallStep = usPostUninstall then
  begin
    if RegValueExists(HKEY_CURRENT_USER, RunSubkey, RunValueName) then
      RegDeleteValue(HKEY_CURRENT_USER, RunSubkey, RunValueName);
  end;
end;
