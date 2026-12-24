#define AppName "Lumen Studio"
#define AppVersion "1.0.0"
[Setup]
AppId={{F6E924D1-567C-4F7E-A5B4-8D8ED2073461}
AppName={#AppName}
AppVersion={#AppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
DefaultDirName={autopf}\Lumen Studio
DefaultGroupName=Lumen Studio
OutputDir=..\dist
OutputBaseFilename=DesktopIDE-Setup
Compression=lzma2
SolidCompression=yes
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
[Icons]
Name: "{group}\Lumen Studio"; Filename: "{app}\ai_desktop_ide.exe"
Name: "{autodesktop}\Lumen Studio"; Filename: "{app}\ai_desktop_ide.exe"
[Run]
Filename: "{app}\ai_desktop_ide.exe"; Description: "Launch Lumen Studio"; Flags: nowait postinstall skipifsilent

