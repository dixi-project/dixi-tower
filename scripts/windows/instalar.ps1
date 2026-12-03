<#
.SYNOPSIS
  Instala Dixi Tower en Windows dentro de WSL2 (Ubuntu) y lo deja siempre encendido.
  Installs Dixi Tower on Windows inside WSL2 (Ubuntu) and keeps it always on.

.DESCRIPTION
  Se puede correr varias veces: retoma donde se quedó.
    1. Instala WSL y Ubuntu si faltan (requiere administrador y, a veces, reiniciar).
    2. Instala tmux, git, python3, pipx y gh dentro de Ubuntu.
    3. Activa systemd en WSL si hace falta (pide confirmación: reinicia WSL).
    4. Instala o actualiza Dixi Tower con pipx y lo deja como servicio.
    5. Espera al panel en http://localhost:4310/, muestra `dixi-tower doctor` y lo abre.
  El motor (Claude Code o Codex) y su sesión se instalan después, dentro de Ubuntu.

  Uso / Usage (PowerShell):
    irm https://raw.githubusercontent.com/dixi-project/dixi-tower/main/scripts/windows/instalar.ps1 -OutFile $env:TEMP\instalar-dixi-tower.ps1
    powershell -ExecutionPolicy Bypass -File $env:TEMP\instalar-dixi-tower.ps1

.PARAMETER Distro
  Distribución de WSL que se usa o se instala. Por defecto, Ubuntu.

.PARAMETER SinAbrir
  No abre el panel en el navegador al terminar.

.PARAMETER Si
  Responde que sí a la confirmación de reiniciar WSL para activar systemd.
#>
[CmdletBinding()]
param(
  [string]$Distro = 'Ubuntu',
  [switch]$SinAbrir,
  [switch]$Si
)

$ErrorActionPreference = 'Stop'
# wsl.exe escribe en UTF-16 salvo que se le pida UTF-8.
$env:WSL_UTF8 = '1'

$Idioma = 'en'
if ((Get-UICulture).TwoLetterISOLanguageName -eq 'es') { $Idioma = 'es' }

$Textos = @{
  es = @{
    titulo = 'Dixi Tower para Windows (WSL2)'
    falta_wsl = 'Falta WSL o la distribución {0}.'
    necesita_admin = 'Para instalar WSL hace falta PowerShell como administrador. Ábrelo así y vuelve a correr este script.'
    instalando_wsl = 'Instalando WSL y {0}… (puede tardar unos minutos)'
    reiniciar = 'Listo. Ahora: 1) reinicia Windows si te lo pidió, 2) abre {0} desde el menú Inicio una vez y crea tu usuario, 3) vuelve a correr este script.'
    sin_usuario = '{0} todavía no tiene tu usuario (entra como root). Ábrelo una vez desde el menú Inicio, crea tu usuario y vuelve a correr este script.'
    usando = 'Usando la distribución {0}.'
    paquetes = 'Instalando tmux, git, python3, pipx y gh dentro de {0} (pide la contraseña de administrador de Linux si hace falta)…'
    systemd_falta = 'systemd no está activo en WSL y el servicio lo necesita.'
    systemd_aviso = 'Para activarlo hay que reiniciar WSL: se cerrarán las ventanas de Ubuntu y lo que corra dentro de WSL.'
    confirmar = '¿Reiniciar WSL ahora? (s/n)'
    respuesta_si = 's'
    cancelado = 'Cancelado. Vuelve a correr el script cuando puedas reiniciar WSL.'
    systemd_listo = 'systemd activado.'
    instalando_dt = 'Instalando o actualizando Dixi Tower con pipx…'
    servicio = 'Dejando Dixi Tower siempre encendido (servicio)…'
    esperando = 'Esperando al panel en http://localhost:4310/ …'
    listo = 'El panel responde: http://localhost:4310/'
    no_responde = 'El panel no respondió. Revisa el resultado de doctor y, dentro de Ubuntu, `dixi-tower service status`.'
    doctor = 'Revisión de la instalación (dixi-tower doctor):'
    abriendo = 'Abriendo el panel en el navegador…'
    siguiente = 'Para terminar:'
    siguiente_motor = '  - Instala tu motor (Claude Code o Codex) DENTRO de Ubuntu, con sus instrucciones para Linux, e inicia sesión ahí.'
    siguiente_carpeta = '  - Guarda tus repositorios dentro de Linux, en ~/projects (no en C:\), para que git vaya rápido.'
    siguiente_chrome = '  - Usa Chrome para el panel: es el único con el que funcionan las órdenes por voz con «Dixi». Puedes instalarlo como app (⋯ → Aplicaciones).'
    error_paso = 'Falló el paso: {0} (código {1}).'
  }
  en = @{
    titulo = 'Dixi Tower for Windows (WSL2)'
    falta_wsl = 'WSL or the {0} distribution is missing.'
    necesita_admin = 'Installing WSL needs PowerShell as administrator. Open it that way and run this script again.'
    instalando_wsl = 'Installing WSL and {0}… (this can take a few minutes)'
    reiniciar = 'Done. Now: 1) restart Windows if asked, 2) open {0} from the Start menu once and create your user, 3) run this script again.'
    sin_usuario = '{0} does not have your user yet (it runs as root). Open it once from the Start menu, create your user and run this script again.'
    usando = 'Using the {0} distribution.'
    paquetes = 'Installing tmux, git, python3, pipx and gh inside {0}…'
    systemd_falta = 'systemd is not active in WSL and the service needs it.'
    systemd_aviso = 'Turning it on restarts WSL: Ubuntu windows and anything running inside WSL will close.'
    confirmar = 'Restart WSL now? (y/n)'
    respuesta_si = 'y'
    cancelado = 'Cancelled. Run the script again when you can restart WSL.'
    systemd_listo = 'systemd turned on.'
    instalando_dt = 'Installing or upgrading Dixi Tower with pipx…'
    servicio = 'Keeping Dixi Tower always on (service)…'
    esperando = 'Waiting for the panel at http://localhost:4310/ …'
    listo = 'The panel is up: http://localhost:4310/'
    no_responde = 'The panel did not respond. Check the doctor output and, inside Ubuntu, `dixi-tower service status`.'
    doctor = 'Installation check (dixi-tower doctor):'
    abriendo = 'Opening the panel in the browser…'
    siguiente = 'To finish:'
    siguiente_motor = '  - Install your engine (Claude Code or Codex) INSIDE Ubuntu, with its Linux instructions, and sign in there.'
    siguiente_carpeta = '  - Keep your repositories inside Linux, in ~/projects (not on C:\), so git stays fast.'
    siguiente_chrome = '  - Use Chrome for the panel: it is the only browser where “Dixi” voice commands work. You can install it as an app (⋯ → Apps).'
    error_paso = 'Step failed: {0} (code {1}).'
  }
}

function T([string]$Clave) { return $Textos[$Idioma][$Clave] }
function Paso([string]$Texto) { Write-Host ''; Write-Host ('==> ' + $Texto) -ForegroundColor Cyan }

function Distro-Instalada {
  if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { return $null }
  $lista = & wsl.exe --list --quiet 2>$null
  if ($LASTEXITCODE -ne 0) { return $null }
  foreach ($linea in $lista) {
    $nombre = ($linea -replace "`0", '').Trim()
    if ($nombre -eq $Distro -or $nombre.StartsWith($Distro + '-')) { return $nombre }
  }
  return $null
}

# Corre un comando de bash dentro de la distro. Sin comillas dobles dentro: Windows PowerShell 5.1
# las rompe al pasarlas a wsl.exe.
function En-Linux([string]$Comando, [switch]$Root) {
  $argumentos = @('-d', $script:D)
  if ($Root) { $argumentos += @('-u', 'root') }
  $argumentos += @('--', 'bash', '-lc', $Comando)
  & wsl.exe @argumentos
  return $LASTEXITCODE
}

function Exigir([int]$Codigo, [string]$Paso) {
  if ($Codigo -ne 0) { Write-Host ((T 'error_paso') -f $Paso, $Codigo) -ForegroundColor Red; exit 1 }
}

Write-Host (T 'titulo') -ForegroundColor Green

# 1. WSL y la distribución.
$script:D = Distro-Instalada
if (-not $script:D) {
  Paso ((T 'falta_wsl') -f $Distro)
  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host (T 'necesita_admin') -ForegroundColor Yellow
    exit 1
  }
  Paso ((T 'instalando_wsl') -f $Distro)
  & wsl.exe --install -d $Distro
  Exigir $LASTEXITCODE 'wsl.exe --install'
  Write-Host ''
  Write-Host ((T 'reiniciar') -f $Distro) -ForegroundColor Yellow
  exit 0
}
Write-Host ((T 'usando') -f $script:D)

$uid = ((& wsl.exe -d $script:D -- id -u) -join '').Trim()
if ($uid -eq '0' -or -not $uid) {
  Write-Host ((T 'sin_usuario') -f $script:D) -ForegroundColor Yellow
  exit 1
}

# 2. Requisitos dentro de Linux.
Paso ((T 'paquetes') -f $script:D)
& wsl.exe -d $script:D -u root -- bash -lc ('apt-get update -qq && DEBIAN_FRONTEND=noninteractive ' +
  'apt-get install -y -qq tmux git python3 pipx gh')
Exigir $LASTEXITCODE 'apt-get install'

# 3. systemd, que necesita el servicio.
if ((En-Linux 'test -d /run/systemd/system') -ne 0) {
  Paso (T 'systemd_falta')
  Write-Host (T 'systemd_aviso') -ForegroundColor Yellow
  $conf = "if grep -q '^\[boot\]' /etc/wsl.conf 2>/dev/null; then if grep -q '^systemd=' /etc/wsl.conf; then " +
    "sed -i 's/^systemd=.*/systemd=true/' /etc/wsl.conf; else sed -i '/^\[boot\]/a systemd=true' /etc/wsl.conf; fi; " +
    "else printf '\n[boot]\nsystemd=true\n' >> /etc/wsl.conf; fi"
  $seguir = $Si
  if (-not $seguir) {
    $respuesta = Read-Host (T 'confirmar')
    $seguir = ($respuesta.Trim().ToLower() -eq (T 'respuesta_si'))
  }
  if (-not $seguir) { Write-Host (T 'cancelado'); exit 1 }
  Exigir (En-Linux $conf -Root) '/etc/wsl.conf'
  & wsl.exe --shutdown
  Start-Sleep -Seconds 3
  Exigir (En-Linux 'test -d /run/systemd/system') 'systemd'
  Write-Host (T 'systemd_listo')
}

# 4. Dixi Tower y su servicio.
Paso (T 'instalando_dt')
Exigir (En-Linux ('pipx ensurepath >/dev/null 2>&1; ' +
  'if pipx list --short 2>/dev/null | grep -q ^dixi-tower; then pipx upgrade dixi-tower; else pipx install dixi-tower; fi')) 'pipx'
Paso (T 'servicio')
Exigir (En-Linux 'PATH=$HOME/.local/bin:$PATH; dixi-tower service install') 'dixi-tower service install'

# 5. Comprobar, revisar y abrir.
Paso (T 'esperando')
$responde = $false
for ($i = 0; $i -lt 30; $i++) {
  try {
    $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 -Uri 'http://localhost:4310/api/salud'
    if ($r.StatusCode -eq 200) { $responde = $true; break }
  } catch { }
  Start-Sleep -Seconds 2
}
if ($responde) { Write-Host (T 'listo') -ForegroundColor Green } else { Write-Host (T 'no_responde') -ForegroundColor Yellow }

Paso (T 'doctor')
[void](En-Linux 'PATH=$HOME/.local/bin:$PATH; dixi-tower doctor')

if ($responde -and -not $SinAbrir) {
  Paso (T 'abriendo')
  Start-Process 'http://localhost:4310/'
}

Write-Host ''
Write-Host (T 'siguiente') -ForegroundColor Green
Write-Host (T 'siguiente_motor')
Write-Host (T 'siguiente_carpeta')
Write-Host (T 'siguiente_chrome')
