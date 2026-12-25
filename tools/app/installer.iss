; Windows installer of reHLSW. Built by tools/app/pack.ps1:
;   ISCC /DVersion=N.N.N /DSource=<packed folder> /DOut=<output folder> /DIcon=<app_icon.ico> tools\app\installer.iss
; Per user, no admin rights. The profile (%APPDATA%\reHLSW) is never touched.

#ifndef Version
  #error Version is not set
#endif
#ifndef Source
  #error Source is not set
#endif
; a test build installs beside a real one: /DAppKey=<other GUID> /DAppTitle=<other name>
#ifndef AppKey
  #define AppKey "6F1B6C0E-7C55-4E0B-9B6E-2A6D0D3C9A41"
#endif
#ifndef AppTitle
  #define AppTitle "reHLSW"
#endif
#ifndef Out
  #define Out "."
#endif

[Setup]
AppId={{{#AppKey}}
AppName={#AppTitle}
AppVersion={#Version}
AppVerName={#AppTitle} {#Version}
AppPublisher=reHLSW
AppPublisherURL=https://github.com/triple030/reHLSW
AppSupportURL=https://github.com/triple030/reHLSW/issues
AppCopyright=Copyright (C) 2026 reHLSW authors
LicenseFile=..\..\LICENSE.txt
VersionInfoVersion={#Version}
VersionInfoProductName={#AppTitle}
VersionInfoProductVersion={#Version}
DefaultDirName={localappdata}\Programs\{#AppTitle}
DefaultGroupName={#AppTitle}
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.14393
OutputDir={#Out}
OutputBaseFilename=rehlsw-{#Version}-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayName={#AppTitle}
UninstallDisplayIcon={app}\rehlsw.exe
CloseApplications=yes
RestartApplications=no
#ifdef Icon
SetupIconFile={#Icon}
#endif
#ifdef SignTool
SignTool={#SignTool}
SignedUninstaller=yes
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
Name: "urlprotocol"; Description: "Register rehlsw:// links"; Flags: unchecked

[Registry]
Root: HKCU; Subkey: "Software\Classes\rehlsw"; ValueType: string; ValueName: ""; ValueData: "URL:reHLSW link"; Tasks: urlprotocol
Root: HKCU; Subkey: "Software\Classes\rehlsw"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""; Tasks: urlprotocol
Root: HKCU; Subkey: "Software\Classes\rehlsw\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\rehlsw.exe"" ""%1"""; Tasks: urlprotocol

[InstallDelete]
; files of an older version that the new one no longer has
Type: filesandordirs; Name: "{app}\data\flutter_assets"
Type: filesandordirs; Name: "{app}\data\shipped"
Type: files; Name: "{app}\LICENSE"
Type: files; Name: "{app}\THIRD-PARTY-NOTICES.md"
Type: files; Name: "{app}\native_assets.json"

[Files]
Source: "{#Source}\*"; DestDir: "{app}"; Excludes: "data\user\*,*.pdb"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppTitle}"; Filename: "{app}\rehlsw.exe"
Name: "{userdesktop}\{#AppTitle}"; Filename: "{app}\rehlsw.exe"; Tasks: desktopicon

[Run]
; an update started by the program (/RELAUNCH=1, silent): the program comes back
Filename: "{app}\rehlsw.exe"; Parameters: "--restart"; Flags: nowait; Check: Relaunch
Filename: "{app}\rehlsw.exe"; Description: "{cm:LaunchProgram,reHLSW}"; Flags: nowait postinstall skipifsilent

[Code]
function Relaunch: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Cmd, ExpectedCmd: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\rehlsw\shell\open\command', '', Cmd) then
    begin
      ExpectedCmd := Lowercase('"' + ExpandConstant('{app}\rehlsw.exe') + '" "%1"');
      if Lowercase(Trim(Cmd)) = ExpectedCmd then
        RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\rehlsw');
    end;
  end;
end;
