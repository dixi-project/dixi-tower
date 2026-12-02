#!/usr/bin/env bash
# Script de instalación para Windows (scripts/windows/instalar.ps1): WSL2 + Ubuntu + Dixi Tower.
#
# No hay Windows en la CI: estas pruebas fijan su estructura y, si hay PowerShell (pwsh viene en
# los runners de GitHub), que no tenga errores de sintaxis.
#
# Contrato que fijan estas pruebas:
#   archivo     scripts/windows/instalar.ps1 con BOM UTF-8 (Windows PowerShell 5.1 lee como ANSI
#               un archivo sin BOM y rompería los acentos)
#   5.1         sin sintaxis exclusiva de PowerShell 7 (operadores ?? ?. && ||, ternario `? :`)
#   pasos       instala WSL y la distro (wsl.exe --install, con administrador), instala tmux, git,
#               python3, pipx y gh como root, activa systemd en /etc/wsl.conf pidiendo
#               confirmación antes de wsl.exe --shutdown, instala o actualiza dixi-tower con pipx,
#               `dixi-tower service install`, espera /api/salud en localhost:4310 y corre
#               `dixi-tower doctor`
#   idioma      textos en es y en con las mismas claves, elegidos por la cultura de Windows; toda
#               clave usada con T existe
#   docs        el manual (es y en) explica cómo descargarlo y correrlo
#
#   tests/instalar-windows.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PS1="$AQUI/scripts/windows/instalar.ps1"
export PS1 AQUI
fallos=0

python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
p = os.environ["PS1"]
if not os.path.exists(p):
    debe("existe scripts/windows/instalar.ps1", False); sys.exit(1)
crudo = open(p, "rb").read()
debe("lleva BOM UTF-8", crudo.startswith(b"\xef\xbb\xbf"))
s = crudo.decode("utf-8-sig")
# Código sin comentarios ni cadenas, para buscar operadores de PowerShell 7.
sin = re.sub(r"<#.*?#>", "", s, flags=re.S)
sin = re.sub(r"(?m)#.*$", "", sin)
sin = re.sub(r"'[^'\n]*'", "''", sin)
sin = re.sub(r'"[^"\n]*"', '""', sin)
debe("sin ?? ?. && || ni ternario (compatible con Windows PowerShell 5.1)",
     not re.search(r"\?\?|\?\.|&&|\|\||\s\?\s[^\n]*\s:\s", sin) or print("         |", re.findall(r".{0,30}(?:\?\?|\?\.|&&|\|\|).{0,30}", sin)[:3]))
for nombre, patron in (
        ("instala WSL y la distro con wsl.exe --install", r"wsl\.exe\s+--install"),
        ("comprueba que corre como administrador", r"WindowsBuiltInRole\]::Administrator"),
        ("instala tmux, git, python3, pipx y gh como root", r"-u\s+root[^\n]*\n?[^\n]*apt-get install[^\n]*tmux[^\n]*git[^\n]*python3[^\n]*pipx[^\n]*gh"),
        ("activa systemd en /etc/wsl.conf", r"/etc/wsl\.conf"),
        ("pide confirmación antes de wsl.exe --shutdown", r"Read-Host[\s\S]{0,400}wsl\.exe\s+--shutdown"),
        ("instala o actualiza con pipx", r"pipx install dixi-tower[\s\S]{0,200}pipx upgrade dixi-tower|pipx upgrade dixi-tower[\s\S]{0,200}pipx install dixi-tower"),
        ("deja el servicio instalado", r"dixi-tower service install"),
        ("espera /api/salud en localhost:4310", r"localhost:4310/api/salud"),
        ("corre dixi-tower doctor", r"dixi-tower doctor"),
        ("lee la salida de wsl en UTF-8", r"WSL_UTF8"),
):
    debe(nombre, re.search(patron, s) is not None)
bloques = {}
for idioma in ("es", "en"):
    m = re.search(idioma + r"\s*=\s*@\{(.*?)\n\s*\}", s, re.S)
    bloques[idioma] = set(re.findall(r"(?m)^\s*([A-Za-z_]+)\s*=", m.group(1))) if m else set()
debe("textos es y en con las mismas claves", bloques["es"] and bloques["es"] == bloques["en"]
     or print("         | solo es:", bloques["es"] - bloques["en"], "solo en:", bloques["en"] - bloques["es"]))
usadas = set(re.findall(r"\bT\s+'([A-Za-z_]+)'", s))
debe("toda clave usada con T existe", usadas and usadas <= bloques["es"] or print("         | faltan:", usadas - bloques["es"]))
debe("elige el idioma por la cultura de Windows", "Get-UICulture" in s or "Get-Culture" in s)
for doc in ("docs/manual.es.md", "docs/manual.md"):
    t = open(os.path.join(os.environ["AQUI"], doc), encoding="utf-8").read()
    debe(f"{doc} explica cómo correrlo", "scripts/windows/instalar.ps1" in t and "-ExecutionPolicy Bypass" in t)
sys.exit(1 if f else 0)
PY

echo "Sintaxis (PowerShell)"
if command -v pwsh >/dev/null 2>&1 && [ -f "$PS1" ]; then
  if pwsh -NoProfile -Command '$e=$null;$t=$null;[void][System.Management.Automation.Language.Parser]::ParseFile($env:PS1,[ref]$t,[ref]$e);if($e.Count){$e|ForEach-Object{$_.ToString()};exit 1}'; then
    echo "  ok   sin errores de sintaxis"
  else
    echo "  FAIL errores de sintaxis"; fallos=$((fallos + 1))
  fi
else
  echo "  (omitido: falta pwsh)"
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
