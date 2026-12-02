#!/usr/bin/env bash
# Voz: las casillas «Escuchar «Dixi»» y «Responder con voz» se aplican al marcarlas.
#
# Antes solo se aplicaban al pulsar Guardar: quien marcaba «Escuchar «Dixi»» y cerraba el
# diálogo se quedaba sin escucha. «Mostrar lo que oye» ya era inmediata.
#
# Contrato que fijan estas pruebas:
#   - $('aj-voz') tiene un listener 'change' que guarda 'torre.voz' y llama a activarEscucha()
#     o desactivarEscucha() en el momento (el clic cuenta como gesto para descargar el idioma)
#   - $('aj-voz-habla') tiene un listener 'change' que guarda 'torre.voz.habla'
#   - el envío del formulario ya no activa ni desactiva la escucha (no la arranca dos veces)
#   - claves voz_activar y voz_hablar siguen en los 5 idiomas
#
#   tests/voz-inmediata.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-inm.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-inm-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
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
js = panel.JS.replace(" ", "")
def listener(id_):
    m = re.search(r"\$\('" + re.escape(id_) + r"'\)\.addEventListener\('change',function\(\)\{(.*?)\}\);", js, re.S)
    return m.group(1) if m else ""
v = listener("aj-voz")
debe("«Escuchar «Dixi»» se guarda al marcarla", "localStorage.setItem('torre.voz'" in v)
debe("y activa o desactiva la escucha en el momento", "activarEscucha()" in v and "desactivarEscucha()" in v)
h = listener("aj-voz-habla")
debe("«Responder con voz» se guarda al marcarla", "localStorage.setItem('torre.voz.habla'" in h)
i = js.find("$('form-ajustes').addEventListener('submit'")
envio = js[i:js.find("});", i)]
debe("Guardar ya no activa ni desactiva la escucha", i >= 0 and "activarEscucha()" not in envio and "desactivarEscucha()" not in envio)
debe("claves voz_activar y voz_hablar en los 5 idiomas",
     all(panel.CAT[l].get("voz_activar") and panel.CAT[l].get("voz_hablar") for l in ("es", "en", "pt", "fr", "de")))
print("\nTodo pasó." if not f else "\nHubo fallos.")
sys.exit(1 if f else 0)
PY
