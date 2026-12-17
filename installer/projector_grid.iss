#ifdef Beta
#define AppName "Projector Grid Beta"
#else
#define AppName "Projector Grid"
#endif
#define AppExeName "projector_grid.exe"
#define AppPublisher "Aleksei Vlasov"
#ifndef BundleDir
#define BundleDir "build\windows\x64\runner\Release"
#endif

[Setup]
#ifdef Beta
AppId={{AB759A10-02DD-4BB9-A407-ABF590727990}
#endif
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=installer\output\
OutputBaseFilename=ProjectorGrid_Setup_{#AppVersion}
Compression=lzma
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
#ifdef Beta
SetupIconFile=windows\runner\resources\app_icon_beta.ico
#else
SetupIconFile=windows\runner\resources\app_icon.ico
#endif
UninstallDisplayIcon={app}\{#AppExeName}
VersionInfoVersion={#NumericVersion}
SourceDir=..\

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#ifdef VcRuntime
Source: "{#VcRuntime}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
#endif

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
