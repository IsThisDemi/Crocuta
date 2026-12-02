; Crocuta's installer for Windows, with Inno Setup 6.
; Launched by tool\build_windows.ps1, which passes version and folders:
;   ISCC /DAppVersion=0.1.0+1 /DSourceDir=... /DOutDir=... windows_installer.iss
;
; Per-user install, without administrator rights: it's a personal app,
; and asking for UAC for a music player would be out of place.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
; A fixed id: it's what makes an update be recognized as such
; instead of installing a second copy next to the first.

AppId={{8C3F5A2E-6B1D-4E9A-9F27-3D6C0B5E7A41}
AppName=Crocuta
AppVersion={#AppVersion}
AppPublisher=Crocuta
DefaultDirName={localappdata}\Programs\Crocuta
DefaultGroupName=Crocuta
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir={#OutDir}
OutputBaseFilename=Crocuta-{#AppVersion}-windows-setup
SetupIconFile={#SourceDir}\..\..\..\..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Crocuta.exe
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Crocuta"; Filename: "{app}\Crocuta.exe"
Name: "{autodesktop}\Crocuta"; Filename: "{app}\Crocuta.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Crocuta.exe"; Description: "{cm:LaunchProgram,Crocuta}"; Flags: nowait postinstall skipifsilent
