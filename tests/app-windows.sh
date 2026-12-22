#!/usr/bin/env bash
# Instalador de Dixi Tower para Windows (apps/windows): un .exe de Inno Setup que deja en el menú
# Inicio un acceso «Dixi Tower». Al abrirlo, el lanzador abre el panel en una ventana propia de Edge
# si responde; si no, arranca el servicio dentro de WSL, o corre scripts/windows/instalar.ps1.
#
# Estas pruebas fijan la estructura y corren en cualquier sistema. La prueba real (compilar,
# instalar, lanzar y desinstalar) es tests/windows/instalador.ps1, en la máquina Windows de la CI.
#
# Contrato que fijan estas pruebas:
#   apps/windows/dixi-tower.iss   AppId fijo; versión por /DVersion; instalación por usuario
#               (PrivilegesRequired=lowest, sin administrador); Windows 10 2004 o posterior (WSL2);
#               salida dist/DixiTower-<versión>-setup.exe; lleva abrir.ps1, instalar.ps1 de
#               scripts/windows y el ícono; acceso en el menú Inicio (escritorio opcional) que
#               corre abrir.ps1 con powershell.exe oculto; ofrece abrirla al terminar, salvo en
#               modo silencioso; asistente en es, en, pt, fr y de
#   apps/windows/abrir.ps1        con BOM UTF-8 y sin sintaxis exclusiva de PowerShell 7;
#               -Paso imprime qué haría (ventana, arrancar o asistente); la ventana es Edge con
#               --app= (o el navegador si no hay Edge); arranca con `dixi-tower service install`
#               dentro de la distro; el asistente es instalar.ps1 -SinAbrir en una consola visible
#   apps/windows/dixi-tower.ico   existe y es un ICO
#   ci.yml      trabajo app-windows en windows-latest que corre tests/windows/instalador.ps1
#
#   tests/app-windows.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
W="$AQUI/apps/windows"
ISS="$W/dixi-tower.iss"
ABRIR="$W/abrir.ps1"
fallos=0
debe() { if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
tiene() { grep -qiE -- "$2" "$1" 2>/dev/null; }

echo "1. Script de Inno Setup"
[ -f "$ISS" ]; debe "existe apps/windows/dixi-tower.iss" $?
tiene "$ISS" '^AppId=\{\{[0-9A-F-]{36}\}'; debe "AppId fijo (GUID)" $?
tiene "$ISS" '#ifndef Version' && tiene "$ISS" '^AppVersion=\{#Version\}'; debe "la versión llega por /DVersion" $?
tiene "$ISS" '^PrivilegesRequired=lowest'; debe "se instala por usuario, sin administrador" $?
tiene "$ISS" '^MinVersion=10\.0\.19041'; debe "exige Windows 10 2004 o posterior (WSL2)" $?
tiene "$ISS" '^OutputBaseFilename=DixiTower-\{#Version\}-setup'; debe "genera DixiTower-<versión>-setup.exe" $?
tiene "$ISS" '^OutputDir=.*dist'; debe "lo deja en dist/" $?
tiene "$ISS" 'Source: *"abrir\.ps1"'; debe "lleva abrir.ps1" $?
tiene "$ISS" 'Source: *"[^"]*scripts\\windows\\instalar\.ps1"'; debe "lleva scripts/windows/instalar.ps1" $?
tiene "$ISS" 'Source: *"dixi-tower\.ico"' && tiene "$ISS" '^SetupIconFile=dixi-tower\.ico'; debe "lleva el ícono" $?
tiene "$ISS" 'Name: *"\{autoprograms\}\\Dixi Tower"'; debe "acceso «Dixi Tower» en el menú Inicio" $?
tiene "$ISS" 'Name: *"\{autodesktop\}\\Dixi Tower".*Tasks: *escritorio'; debe "acceso en el escritorio, opcional" $?
grep -E '\{auto(programs|desktop)\}' "$ISS" | grep -qv 'powershell\.exe'; [ $? != 0 ]; debe "los accesos corren powershell.exe" $?
grep -E '\{auto(programs|desktop)\}' "$ISS" | grep -v -- '-WindowStyle Hidden' | grep -q .; [ $? != 0 ]; debe "oculto (-WindowStyle Hidden)" $?
grep -E '\{auto(programs|desktop)\}' "$ISS" | grep -v 'abrir\.ps1' | grep -q .; [ $? != 0 ]; debe "y abren abrir.ps1" $?
grep -iE '^Filename:.*abrir\.ps1' "$ISS" | grep -q 'postinstall' && grep -iE '^Filename:.*abrir\.ps1' "$ISS" | grep -q 'skipifsilent'
debe "ofrece abrirla al terminar, salvo en modo silencioso" $?
for l in Spanish BrazilianPortuguese French German; do
  tiene "$ISS" "compiler:Languages\\\\$l\\.isl"; debe "asistente en $l" $?
done
tiene "$ISS" 'compiler:Default\.isl'; debe "asistente en inglés" $?

echo "2. Lanzador abrir.ps1"
[ -f "$ABRIR" ]; debe "existe apps/windows/abrir.ps1" $?
[ "$(head -c3 "$ABRIR" | od -An -tx1 | tr -d ' ')" = efbbbf ]; debe "con BOM UTF-8 (Windows PowerShell 5.1)" $?
sin_comentarios() { sed -e 's/#.*$//' "$ABRIR"; }
sin_comentarios | grep -qE '\?\?|\?\.|&&|\|\||\$[A-Za-z_]+ \? '; [ $? != 0 ]; debe "sin sintaxis exclusiva de PowerShell 7" $?
tiene "$ABRIR" '\[switch\]\$Paso'; debe "tiene -Paso" $?
for p in ventana arrancar asistente; do tiene "$ABRIR" "'$p'"; debe "-Paso puede responder $p" $?; done
tiene "$ABRIR" 'msedge' && tiene "$ABRIR" '--app='; debe "la ventana es Edge en modo app" $?
tiene "$ABRIR" 'api/salud'; debe "comprueba el panel en /api/salud" $?
tiene "$ABRIR" 'dixi-tower service install'; debe "arranca el servicio dentro de WSL" $?
tiene "$ABRIR" 'instalar\.ps1' && tiene "$ABRIR" '-SinAbrir'; debe "el asistente es instalar.ps1 -SinAbrir" $?
if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -Command "\$e=\$null; [void][System.Management.Automation.Language.Parser]::ParseFile('$ABRIR',[ref]\$null,[ref]\$e); if (\$e) { \$e; exit 1 }" >/dev/null
  debe "sintaxis válida (pwsh)" $?
else
  echo "  (omitido: sin pwsh para revisar la sintaxis)"
fi

echo "3. Ícono"
[ "$(head -c4 "$W/dixi-tower.ico" 2>/dev/null | od -An -tx1 | tr -d ' ')" = 00000100 ]; debe "apps/windows/dixi-tower.ico es un ICO" $?

echo "4. CI"
if ! python3 -c "import yaml" 2>/dev/null; then
  echo "  (omitido: falta PyYAML; en ubuntu-latest viene instalado)"
else
python3 - "$AQUI/.github/workflows/ci.yml" <<'PY' || fallos=$((fallos + 1))
import sys, yaml
j = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"].get("app-windows")
ok = j is not None and str(j.get("runs-on", "")).startswith("windows") \
    and "tests/windows/instalador.ps1" in "\n".join(str(s.get("run", "")) for s in j.get("steps", [])) \
    and isinstance(j.get("timeout-minutes"), int)
print(("  ok   " if ok else "  FAIL ") + "ci.yml: app-windows en windows corre tests/windows/instalador.ps1")
sys.exit(0 if ok else 1)
PY
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
