; VoxBar for Windows: a per-user installer (no administrator rights) built
; by CI from the release folder. iscc /DAppVersion=1.4.70
; /DSourceDir=<Release folder> /DOutputDir=<dir> voxbar.iss
; Notes live in the user's AppData and stay when VoxBar is uninstalled.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

[Setup]
AppId={{81A95641-9703-4521-94BC-291445D27DFB}
AppName=VoxBar
AppVersion={#AppVersion}
AppVerName=VoxBar {#AppVersion}
AppPublisher=VoxBar
AppPublisherURL=https://github.com/huangyingting/voxbar
AppSupportURL=https://github.com/huangyingting/voxbar/issues
AppUpdatesURL=https://github.com/huangyingting/voxbar/releases
DefaultDirName={autopf}\VoxBar
DefaultGroupName=VoxBar
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=voxbar-windows-x64-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\voxbar.exe
UninstallDisplayName=VoxBar
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\VoxBar"; Filename: "{app}\voxbar.exe"
Name: "{autodesktop}\VoxBar"; Filename: "{app}\voxbar.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\voxbar.exe"; Description: "{cm:LaunchProgram,VoxBar}"; Flags: nowait postinstall skipifsilent
