; The Windows installer. Build it with:
;   iscc /DVersion=0.9.0 packaging\windows\syncter.iss
; It installs for one person, so it never asks for administrator rights.
#define Bundle "..\..\frontend\build\windows\x64\runner\Release"

[Setup]
AppId={{094F547C-3322-4D38-B4A7-AEE90E278144}
AppName=Syncter
AppVersion={#Version}
AppPublisher=Syncter
AppPublisherURL=https://syncter.com
AppSupportURL=https://github.com/SyncterOrg/Syncter/issues
DefaultDirName={autopf}\Syncter
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
LicenseFile=..\..\LICENSE
SetupIconFile=..\..\frontend\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\syncter.exe
OutputDir=..\..\dist
OutputBaseFilename=syncter-{#Version}-windows-x86_64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Syncter"; Filename: "{app}\syncter.exe"

[Run]
Filename: "{app}\syncter.exe"; Description: "{cm:LaunchProgram,Syncter}"; Flags: nowait postinstall skipifsilent
