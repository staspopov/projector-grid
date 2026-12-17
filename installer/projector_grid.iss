#ifdef Beta
#define AppName "Projector Control Beta"
#define OtherName "Projector Control"
#define AppGuid "38D306AB-FCD6-4548-8B4B-85FCF1F2CF78"
#else
#define AppName "Projector Control"
#define OtherName "Projector Control Beta"
#define AppGuid "83AB4A62-E126-49B8-818A-C9F5FFD4B7E5"
#endif
#define AppExeName "projector_control.exe"
#define AppPublisher "Projector Control Team"
#ifndef BundleDir
#define BundleDir "build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{{#AppGuid}}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppSupportURL=https://github.com/staspopov/projector-grid/issues
DisableDirPage=yes
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=installer\output\
OutputBaseFilename=ProjectorControl_Setup_{#AppVersion}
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

[Code]
const
  UninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{{#AppGuid}}_is1';

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Target, Installed: String;
begin
  Result := '';
  Target := RemoveBackslashUnlessRoot(ExpandConstant('{app}'));
  if FileExists(AddBackslash(Target) + 'projector_grid.exe') then
    Result := 'Choose a separate folder. This folder contains a legacy installation.'
  else if PathSame(Target, ExpandConstant('{autopf}\{#OtherName}')) then
    Result := 'This folder is reserved for {#OtherName}.'
  else if FileExists(AddBackslash(Target) + '{#AppExeName}') then
  begin
    // Both channels use the same EXE name. Only update our own installation.
    if not RegQueryStringValue(HKLM, UninstallKey, 'InstallLocation', Installed) or
       not PathSame(Target, RemoveBackslashUnlessRoot(Installed)) then
      Result := 'This folder contains another or unrecognized installation.';
  end;
end;
