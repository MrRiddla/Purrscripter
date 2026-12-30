; Inno Setup script. Build with:  ISCC.exe installer\Purrscripter.iss
; Installs for the current user only, so no administrator prompt is needed for the app
; and the app can write its logs and models beside itself.

[Setup]
AppId={{7B1F4C2E-9A53-4E0B-8C6D-2F5A1D9E3B47}
AppName=Purrscripter
AppVersion=1.1.0
AppPublisher=Field Notes Advisory - Clark Riddle
AppPublisherURL=https://github.com/MrRiddla/Purrscripter
DefaultDirName={localappdata}\Programs\Purrscripter
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
LicenseFile=..\LICENSE
SetupIconFile=..\assets\purrscripter.ico
UninstallDisplayIcon={app}\assets\purrscripter.ico
OutputDir=Output
OutputBaseFilename=Purrscripter-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "Put a Purrscripter icon on the desktop"
Name: "documents"; Description: "Read scanned documents and photos of pages (downloads about 600 MB more)"

[Files]
Source: "..\*.ps1"; Excludes: "*.before-*,*.classic.ps1,*.modern.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\*.py"; Excludes: "*.before-*"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\assets\*"; Excludes: "*.webp"; DestDir: "{app}\assets"; Flags: ignoreversion
Source: "..\requirements.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\requirements-documents.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\documents\*.py"; DestDir: "{app}\documents"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "Install-Parts.ps1"; DestDir: "{app}\installer"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Purrscripter"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File ""{app}\Transcriber.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\assets\purrscripter.ico"
Name: "{userdesktop}\Purrscripter"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File ""{app}\Transcriber.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\assets\purrscripter.ico"; Tasks: desktopicon

[Run]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\installer\Install-Parts.ps1"""; StatusMsg: "Getting Python, ffmpeg and the speech libraries..."; Flags: waituntilterminated skipifsilent; Tasks: not documents
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\installer\Install-Parts.ps1"" -Documents"; StatusMsg: "Getting Python, ffmpeg, the libraries and the document readers..."; Flags: waituntilterminated skipifsilent; Tasks: documents

; Jobs, reviews and logs are the person's own records and are left behind on uninstall.
[UninstallDelete]
Type: filesandordirs; Name: "{app}\models"
Type: filesandordirs; Name: "{app}\__pycache__"
Type: filesandordirs; Name: "{app}\documents\venv"
Type: filesandordirs; Name: "{app}\documents\__pycache__"
