#ifndef AppVersion
  #define AppVersion "1.2.0"
#endif

[Setup]
AppName=AutoShut
AppVersion={#AppVersion}
DefaultDirName={autopf}\AutoShut
DefaultGroupName=AutoShut
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=Output
OutputBaseFilename=AutoShutInstaller
Compression=lzma
SolidCompression=yes
CloseApplications=yes

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "*.pdb,*.lib,*.exp"; Flags: ignoreversion recursesubdirs

[InstallDelete]
Type: files; Name: "{app}\idle_server.exe"
Type: files; Name: "{app}\icudtl.dat"

[Icons]
Name: "{group}\AutoShut"; Filename: "{app}\autoshut.exe"

[Run]
Filename: "{app}\autoshut.exe"; Description: "{cm:LaunchProgram,AutoShut}"; Flags: nowait postinstall skipifsilent
