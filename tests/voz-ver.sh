#!/usr/bin/env bash
# Voz: casilla «Mostrar lo que oye» para revisar qué transcribe el navegador.
#
# Contrato que fijan estas pruebas:
#   html      Configuración › Agentes trae <input type="checkbox" id="aj-voz-ver">; clave
#             voz_ver_oido en los 5 idiomas
#   js        la casilla se lee de localStorage 'torre.voz.ver' al abrir la configuración y se
#             guarda al cambiarla (evento change), sin esperar a Guardar
#             vozOir, con 'torre.voz.ver' = '1', muestra cada frase oída (vozT.oido con el texto
#             tal cual) antes de interpretarla, aunque no lleve «Dixi»; vozDecir la conserva junto a
#             la respuesta
#
#   tests/voz-ver.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-ver.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-ver-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"

python3 -B - <<'PY'
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    a = h[h.index('id="pan-agentes"'):]; a = a[:a.index('role="tabpanel"', 10)]
    ok = ok and re.search(r'<input type="checkbox" id="aj-voz-ver">', a) is not None and bool(panel.CAT[i].get("voz_ver_oido"))
debe("casilla #aj-voz-ver en Configuración › Agentes y clave voz_ver_oido en los 5 idiomas", ok)
js = panel.JS.replace(" ", "")
debe("se lee al abrir la configuración", "$('aj-voz-ver').checked=localStorage.getItem('torre.voz.ver')==='1'" in js)
debe("se guarda al cambiarla, sin Guardar", re.search(r"\$\('aj-voz-ver'\)\.addEventListener\('change'", js) is not None
     and "localStorage.setItem('torre.voz.ver'" in js)
i = js.find("functionvozOir(")
cuerpo = js[i:js.find("functionvozHacer(", i)]
debe("vozOir muestra cada frase oída cuando está activa", "localStorage.getItem('torre.voz.ver')==='1'" in cuerpo and "vozT.oido" in cuerpo)
j = js.find("functionvozDecir(")
debe("vozDecir conserva lo oído junto a la respuesta", "vozVisto" in js[j:js.find("functionvozOir(", j)])
print("\nTodo pasó." if not f else "\nHubo fallos.")
sys.exit(1 if f else 0)
PY
