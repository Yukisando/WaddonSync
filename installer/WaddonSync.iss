#define MyAppName "WaddonSync"
#define MyAppPublisher "ColdSnap"
#define MyAppURL "https://github.com/Yukisando/WaddonSync"
#define MyAppExe "waddonsync.exe"
#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif
#ifndef MyOutputBaseFilename
  #define MyOutputBaseFilename "WaddonSync-Setup"
#endif

; Per-user install (1.2.0+): no admin rights, so updates install silently
; without a UAC prompt. Copies from 1.1.x sit in Program Files (admin
; install); the first per-user install removes that copy (one UAC prompt).
[Setup]
AppId={{C95A7A4B-EA8E-4A26-BEF5-EEAFEE128C34}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
VersionInfoVersion={#MyAppVersion}
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
AllowNoIcons=yes
OutputBaseFilename={#MyOutputBaseFilename}
OutputDir=..
SetupIconFile=..\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExe}
UninstallDisplayName={#MyAppName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop icon"; GroupDescription: "Additional icons:"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Files of an older build that this one no longer ships.
Type: filesandordirs; Name: "{app}\data"

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExe}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent
; Silent installs come from the in-app updater: reopen the app afterwards.
Filename: "{app}\{#MyAppExe}"; Flags: nowait; Check: WizardSilent

[Code]
const
  OldKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{C95A7A4B-EA8E-4A26-BEF5-EEAFEE128C34}_is1';

function OldUninstaller(var Cmd: String): Boolean;
begin
  Result := RegQueryStringValue(HKLM64, OldKey, 'UninstallString', Cmd) or
            RegQueryStringValue(HKLM32, OldKey, 'UninstallString', Cmd);
end;

// After installing for this user, remove the Program Files copy from 1.1.x
// (Windows asks once for permission). Declined = it stays, nothing breaks.
procedure CurStepChanged(CurStep: TSetupStep);
var
  Cmd: String;
  Code: Integer;
begin
  // /NOMIGRATE=1 skips it (tests).
  if (CurStep = ssPostInstall) and (ExpandConstant('{param:NOMIGRATE|0}') <> '1') and OldUninstaller(Cmd) then
  begin
    Cmd := RemoveQuotes(Cmd);
    if FileExists(Cmd) then
      ShellExec('runas', Cmd, '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '',
        SW_HIDE, ewWaitUntilTerminated, Code);
  end;
end;
