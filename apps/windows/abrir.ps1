<#
.SYNOPSIS
  Abre Dixi Tower en Windows: el panel en una ventana propia de Edge.
  Opens Dixi Tower on Windows: the panel in its own Edge window.

.DESCRIPTION
  Lo abre el acceso «Dixi Tower» del menú Inicio que deja el instalador (apps/windows/dixi-tower.iss).
    - Si el panel responde en http://localhost:4310/: lo abre en una ventana de Edge (--app=), o en
      el navegador si no hay Edge.
    - Si no responde y dixi-tower está instalado dentro de WSL: arranca su servicio
      (`dixi-tower service install`), espera al panel y lo abre.
    - Si no: abre una consola con instalar.ps1 (WSL, Ubuntu, requisitos y Dixi Tower) y, al
      terminar, abre el panel si ya responde.

.PARAMETER Paso
  Solo imprime qué haría: ventana, arrancar o asistente. Para las pruebas.

.PARAMETER Panel
  Dirección del panel. Por defecto, http://localhost:4310/.

.PARAMETER Distro
  Distribución de WSL. Por defecto, Ubuntu.

.PARAMETER Wsl
  Ejecutable de WSL. Por defecto, wsl.exe; las pruebas pasan uno simulado.
#>
[CmdletBinding()]
param(
  [switch]$Paso,
  [string]$Panel = 'http://localhost:4310/',
  [string]$Distro = 'Ubuntu',
  [string]$Wsl = 'wsl.exe'
)

$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'
$Aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$Panel = $Panel.TrimEnd('/') + '/'
$TopeArranque = 30

function Panel-Responde {
  try {
    $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 -Uri ($Panel + 'api/salud')
    return ($r.StatusCode -eq 200)
  } catch { return $false }
}

# dixi-tower dentro de la distro: en el PATH de un shell de login o donde lo deja pipx.
function DixiTower-En-Wsl {
  if (-not (Get-Command $Wsl -ErrorAction SilentlyContinue)) { return $false }
  try {
    & $Wsl -d $Distro -- bash -lc 'if command -v dixi-tower >/dev/null 2>&1; then exit 0; fi; test -x $HOME/.local/bin/dixi-tower' 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
  } catch { return $false }
}

function Decidir {
  if (Panel-Responde) { return 'ventana' }
  if (DixiTower-En-Wsl) { return 'arrancar' }
  return 'asistente'
}

function Esperar-Panel([int]$Segundos) {
  for ($i = 0; $i -lt $Segundos; $i++) {
    if (Panel-Responde) { return $true }
    Start-Sleep -Seconds 1
  }
  return $false
}

function Abrir-Ventana {
  try {
    Start-Process -FilePath 'msedge' -ArgumentList @('--app=' + $Panel)
  } catch {
    Start-Process $Panel
  }
}

function Arrancar {
  & $Wsl -d $Distro -- bash -lc 'PATH=$HOME/.local/bin:$PATH; dixi-tower service install' 2>$null | Out-Null
  return (Esperar-Panel $TopeArranque)
}

# instalar.ps1 en una consola visible: puede pedir administrador, reiniciar o crear el usuario de
# Ubuntu, y lo explica en pantalla. -SinAbrir: el panel lo abre este lanzador, en su ventana.
function Asistente {
  $guion = Join-Path $Aqui 'instalar.ps1'
  $argumentos = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', ('"' + $guion + '"'),
    '-Distro', $Distro, '-SinAbrir')
  $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argumentos -PassThru
  # La consola queda abierta (-NoExit) para leer los pasos siguientes; el panel se abre en cuanto
  # responde, mientras la persona la lee.
  for ($i = 0; $i -lt 3600; $i++) {
    if (Panel-Responde) { Abrir-Ventana; return }
    if ($p.HasExited) { return }
    Start-Sleep -Seconds 2
  }
}

$decision = Decidir
if ($Paso) { Write-Output $decision; exit 0 }

switch ($decision) {
  'ventana' { Abrir-Ventana }
  'arrancar' { if (Arrancar) { Abrir-Ventana } else { Asistente } }
  'asistente' { Asistente }
}
