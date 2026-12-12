; VeloGrab Windows Setup Installer Script (Inno Setup 6)
#define MyAppName "VeloGrab"
#define MyAppVersion "1.0.1"
#define MyAppPublisher "Tharusha Akash"
#define MyAppURL "https://github.com/TharushaAkash/MP3-MP4-downloader"
#define MyAppExeName "media_downloader.exe"

[Setup]
AppId={{8E3D5A91-4B2C-4F6D-9C1E-7A2F5B8D0E41}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\..\..\releases
OutputBaseFilename=VeloGrab-Setup-v{#MyAppVersion}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon
Name: "{usersendto}\VeloGrab Share"; Filename: "{app}\{#MyAppExeName}"; Parameters: "--share"; Comment: "Send files with VeloGrab Share"

[Registry]
Root: HKCU; Subkey: "Software\Classes\velograb"; ValueType: string; ValueName: ""; ValueData: "URL:VeloGrab Protocol"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\velograb"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\velograb\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\velograb\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\*\shell\VeloGrabShare"; ValueType: string; ValueName: ""; ValueData: "Send with VeloGrab Share"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\*\shell\VeloGrabShare"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\*\shell\VeloGrabShare"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Player"
Root: HKCU; Subkey: "Software\Classes\*\shell\VeloGrabShare\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" --share ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\*\shell\VeloGrabShare"; ValueType: string; ValueName: ""; ValueData: "Send with VeloGrab Share"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\*\shell\VeloGrabShare"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\*\shell\VeloGrabShare"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Player"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\*\shell\VeloGrabShare\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" --share ""%1"""

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
