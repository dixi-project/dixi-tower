# Prueba real del instalador de Windows, en la máquina Windows de la CI (trabajo app-windows):
# compila apps/windows/dixi-tower.iss con Inno Setup, lo instala en modo silencioso por usuario,
# revisa archivos, acceso del menú Inicio y registro de desinstalación, pregunta al lanzador qué
# haría (-Paso) en sus tres casos y lo desinstala.
#
# WSL2 no corre en las máquinas de GitHub (no hay virtualización anidada): el caso «arrancar» usa
# un wsl.exe simulado. El recorrido completo con WSL se prueba a mano (tests/windows/README.md).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/windows/instalador.ps1
$ErrorActionPreference = 'Stop'
$Raiz = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Version = '9.9.9'
$AppId = '{6F1D2C3B-7A4E-4D8B-9C61-2B5E8F0A7D14}'
$script:fallos = 0
function Debe([string]$Nombre, [bool]$Ok) {
  if ($Ok) { Write-Host ('  ok   ' + $Nombre) } else { Write-Host ('  FAIL ' + $Nombre); $script:fallos++ }
}
$Tmp = Join-Path $env:RUNNER_TEMP ('dixi-instalador-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
if (-not $env:RUNNER_TEMP) { $Tmp = Join-Path $env:TEMP ('dixi-instalador-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null

Write-Host '1. Compilar con Inno Setup'
$iscc = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
if (-not (Test-Path $iscc)) { $c = Get-Command iscc.exe -ErrorAction SilentlyContinue; if ($c) { $iscc = $c.Source } }
Debe 'Inno Setup está en la máquina' (Test-Path $iscc)
& $iscc /Q ('/DVersion=' + $Version) (Join-Path $Raiz 'apps\windows\dixi-tower.iss')
Debe 'ISCC compila sin errores' ($LASTEXITCODE -eq 0)
$Setup = Join-Path $Raiz ('dist\DixiTower-' + $Version + '-setup.exe')
Debe ('genera dist\DixiTower-' + $Version + '-setup.exe') (Test-Path $Setup)
if (-not (Test-Path $Setup)) { exit 1 }

Write-Host '2. Instalar en modo silencioso, por usuario'
$Dir = Join-Path $Tmp 'app'
$p = Start-Process -FilePath $Setup -Wait -PassThru -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', ('/DIR=' + $Dir), ('/LOG=' + (Join-Path $Tmp 'instalar.log')))
Debe 'el instalador termina con código 0' ($p.ExitCode -eq 0)
foreach ($f in @('abrir.ps1', 'instalar.ps1', 'dixi-tower.ico', 'unins000.exe')) { Debe ('instala ' + $f) (Test-Path (Join-Path $Dir $f)) }
$Lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Dixi Tower.lnk'
Debe 'acceso «Dixi Tower» en el menú Inicio del usuario' (Test-Path $Lnk)
if (Test-Path $Lnk) {
  $a = (New-Object -ComObject WScript.Shell).CreateShortcut($Lnk)
  Debe 'el acceso corre powershell.exe' ($a.TargetPath -like '*\powershell.exe')
  Debe 'oculto y con abrir.ps1' (($a.Arguments -like '*-WindowStyle Hidden*') -and ($a.Arguments -like '*abrir.ps1*'))
}
Debe 'sin acceso en el escritorio si no se pidió' (-not (Test-Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Dixi Tower.lnk')))
$Clave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\' + $AppId + '_is1'
Debe 'registro de desinstalación del usuario' (Test-Path $Clave)
if (Test-Path $Clave) { Debe ('versión ' + $Version + ' en el registro') ((Get-ItemProperty $Clave).DisplayVersion -eq $Version) }

Write-Host '3. Lanzador: qué haría (-Paso)'
$Abrir = Join-Path $Dir 'abrir.ps1'
function Paso([string[]]$Extra) {
  $r = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Abrir -Paso @Extra
  return (($r | Out-String).Trim())
}
$Libre = 'http://127.0.0.1:4398/'
Debe 'sin panel y sin WSL: asistente' ((Paso @('-Panel', $Libre, '-Wsl', (Join-Path $Tmp 'no-existe.exe'))) -eq 'asistente')
$WslFalla = Join-Path $Tmp 'wsl-falla.cmd'; Set-Content -Path $WslFalla -Value '@exit /b 1' -Encoding Ascii
Debe 'sin panel y sin dixi-tower en WSL: asistente' ((Paso @('-Panel', $Libre, '-Wsl', $WslFalla)) -eq 'asistente')
$WslOk = Join-Path $Tmp 'wsl-ok.cmd'; Set-Content -Path $WslOk -Value '@exit /b 0' -Encoding Ascii
Debe 'sin panel y con dixi-tower en WSL: arrancar' ((Paso @('-Panel', $Libre, '-Wsl', $WslOk)) -eq 'arrancar')
$Web = Join-Path $Tmp 'web'; New-Item -ItemType Directory -Force -Path (Join-Path $Web 'api') | Out-Null
Set-Content -Path (Join-Path $Web 'api\salud') -Value 'ok' -Encoding Ascii
$srv = Start-Process -FilePath python -PassThru -WindowStyle Hidden -ArgumentList @('-m', 'http.server', '4397', '--bind', '127.0.0.1', '--directory', $Web)
try {
  for ($i = 0; $i -lt 30; $i++) {
    try { if ((Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 -Uri 'http://127.0.0.1:4397/api/salud').StatusCode -eq 200) { break } } catch { }
    Start-Sleep -Milliseconds 500
  }
  Debe 'con el panel respondiendo: ventana' ((Paso @('-Panel', 'http://127.0.0.1:4397/', '-Wsl', $WslFalla)) -eq 'ventana')
} finally { Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue }

Write-Host '4. Desinstalar'
$p = Start-Process -FilePath (Join-Path $Dir 'unins000.exe') -Wait -PassThru -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART')
Debe 'el desinstalador termina con código 0' ($p.ExitCode -eq 0)
for ($i = 0; $i -lt 20 -and (Test-Path $Abrir); $i++) { Start-Sleep -Milliseconds 500 }
Debe 'quita los archivos' (-not (Test-Path $Abrir))
Debe 'quita el acceso del menú Inicio' (-not (Test-Path $Lnk))
Debe 'quita el registro de desinstalación' (-not (Test-Path $Clave))

Write-Host ''
if ($script:fallos -eq 0) { Write-Host 'Todo pasó.'; exit 0 } else { Write-Host ('Hubo fallos: ' + $script:fallos); exit 1 }
