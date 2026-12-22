; AlphaJournal Windows Installer Script (Inno Setup 6)
; Invoked via:
;   iscc /DAppVersion=1.0.0-beta /DAppNumericVersion=1.0.0.1 /DBuildDir=... /DOutputDir=... /DOutputBaseFilename=... packaging\windows\alphajournal.iss

#ifndef AppVersion
  #define AppVersion "1.0.0-beta.10"
#endif
#ifndef AppNumericVersion
  #define AppNumericVersion "1.0.0.11"
#endif
#ifndef BuildDir
  #define BuildDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "AlphaJournal-1.0.0-beta.10-windows-x64-setup"
#endif
#ifndef RepoRoot
  #define RepoRoot "..\.."
#endif

#define AppName "AlphaJournal"
#define AppPublisher "AlphaJournal"
#define AppURL "https://alphajournal.in"
#define AppExeName "AlphaJournal.exe"
#define AppId "{{E9F5D8C1-4A72-4B9E-8C25-52003A1FA001}"

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/help
AppUpdatesURL=https://github.com/NK2552003/TradeX/releases
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
AllowNoIcons=yes
LicenseFile={#RepoRoot}\LICENSE
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
SetupIconFile={#RepoRoot}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
VersionInfoVersion={#AppNumericVersion}
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppNumericVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoDescription=AlphaJournal Installer ({#AppVersion})
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BuildDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BuildDir}\data\*"; DestDir: "{app}\data"; Excludes: "*.pdb,*.exp,*.lib,*.ilk,*.iobj,*.ipdb,*.map,*.symbols"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Registry]
; Register alphajournal:// custom URL protocol for native handoff
Root: HKA; Subkey: "Software\Classes\alphajournal"; ValueType: string; ValueName: ""; ValueData: "URL:AlphaJournal Protocol"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\alphajournal"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\alphajournal\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"",0"
Root: HKA; Subkey: "Software\Classes\alphajournal\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"" ""%1"""

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(AppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
