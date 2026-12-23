; Instalador de Dixi Tower para Windows (Inno Setup 6).
;
; Deja en el menú Inicio un acceso «Dixi Tower» que corre abrir.ps1: abre el panel en una ventana
; propia de Edge y, si hace falta, prepara WSL2 con instalar.ps1. El panel sigue corriendo dentro
; de WSL (Ubuntu), como en el manual («En Windows (WSL2)»).
;
; Compilar (en Windows, desde la raíz del repositorio):
;   ISCC.exe /DVersion=0.5.14 apps\windows\dixi-tower.iss
; Resultado: dist\DixiTower-0.5.14-setup.exe
;
; Se instala por usuario, sin administrador. Desinstalarlo quita la app de Windows, no lo que
; instaló instalar.ps1 dentro de WSL (para eso, `dixi-tower service uninstall` y `pipx uninstall
; dixi-tower` en Ubuntu).

#ifndef Version
  #define Version "0.0.0"
#endif

[Setup]
AppId={{6F1D2C3B-7A4E-4D8B-9C61-2B5E8F0A7D14}
AppName=Dixi Tower
AppVersion={#Version}
AppVerName=Dixi Tower {#Version}
AppPublisher=Dixi Project
AppPublisherURL=https://dixi-tower.dixi-project.com/
AppSupportURL=https://github.com/dixi-project/dixi-tower/issues
AppUpdatesURL=https://dixi-tower.dixi-project.com/
VersionInfoVersion={#Version}
DefaultDirName={autopf}\Dixi Tower
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
MinVersion=10.0.19041
OutputDir=..\..\dist
OutputBaseFilename=DixiTower-{#Version}-setup
SetupIconFile=dixi-tower.ico
UninstallDisplayIcon={app}\dixi-tower.ico
UninstallDisplayName=Dixi Tower
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=auto

[Languages]
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"

[Tasks]
Name: "escritorio"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "abrir.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\scripts\windows\instalar.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "dixi-tower.ico"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Dixi Tower"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\abrir.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\dixi-tower.ico"
Name: "{autodesktop}\Dixi Tower"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\abrir.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\dixi-tower.ico"; Tasks: escritorio

[Run]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\abrir.ps1"""; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Dixi Tower}"; Flags: postinstall nowait skipifsilent runhidden
