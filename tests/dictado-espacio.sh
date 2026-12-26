#!/usr/bin/env bash
# Dictado: un dictado atascado no puede dejar la caja de mensaje sin espacios.
#
# Caso real: la barra espaciadora dejó de escribir espacios en la caja del agente. Mientras el
# panel cree que dicta (`dictando`) o que espera para dictar (`esperaVoz`), descarta la barra.
# Si se pierde el `keyup` (la ventana cambia de foco con la barra pulsada) o el reconocimiento
# nunca avisa de que terminó, ese estado se queda puesto hasta recargar la página.
#
# No usa tmux ni el panel HTTP: inspecciona panel.JS.
#
# Contrato que fijan estas pruebas:
#   abortarVoz()   deja el dictado como apagado pase lo que pase: cancela la espera, suelta el
#                  micrófono, aborta el reconocimiento y vuelve a `dictando=false`
#   barra nueva    una pulsación nueva de la barra (no la repetición de mantenerla, `ev.repeat`)
#                  con el dictado puesto lo apaga en vez de descartar la tecla
#   foco           al perder el foco la caja o la ventana, o al ocultarse la página, se apaga
#   plazo          tras soltar, si el reconocimiento no termina solo en 2 s, se apaga
#
#   tests/dictado-espacio.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-dictado-espacio.XXXXXX")"
export SRC PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-dictado-espacio-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"

python3 -B - <<'PY'
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

js = panel.JS

print("1. abortarVoz()")
m = re.search(r"function abortarVoz\(\)\{(.*?)\n", js)
cuerpo = m.group(1) if m else ""
debe("existe abortarVoz()", bool(m))
debe("cancela la espera de la barra", "clearTimeout(esperaVoz)" in cuerpo and "esperaVoz=null" in cuerpo)
debe("marca el dictado como soltado", "soltado=true" in cuerpo)
debe("aborta el reconocimiento sin fiarse de que avise", "rec.abort()" in cuerpo and "rec.onend=null" in cuerpo)
debe("suelta el micrófono", "soltarMic()" in cuerpo)
debe("deja el dictado apagado", "finVoz()" in cuerpo)

print("2. La barra espaciadora")
m = re.search(r"txt\.addEventListener\('keydown',function\(ev\)\{\s*if\(ev\.key!==' '.*?\}\);", js, re.S)
tecla = m.group(0) if m else ""
debe("el manejador de la barra sigue en la caja", bool(m))
debe("distingue una pulsación nueva de la repetición", "ev.repeat" in tecla)
debe("una pulsación nueva con el dictado puesto lo apaga", re.search(r"!ev\.repeat\)\{?abortarVoz\(\)", tecla) is not None)
debe("solo la repetición se descarta mientras dicta",
     re.search(r"if\(dictando\|\|esperaVoz\)\{ev\.preventDefault\(\);ev\.stopImmediatePropagation\(\);return;\}", tecla) is not None
     and tecla.index("abortarVoz()") < tecla.index("ev.preventDefault()"))
debe("con texto, la barra sigue escribiendo un espacio", "if(txt.value!=='')return;" in tecla)

print("3. Foco y plazo")
debe("al perder el foco la caja, se apaga", re.search(r"txt\.addEventListener\('blur',function\(\)\{if\(dictando\|\|esperaVoz\)abortarVoz\(\);\}\)", js) is not None)
debe("al perder el foco la ventana, se apaga", re.search(r"window\.addEventListener\('blur',function\(\)\{if\(dictando\|\|esperaVoz\)abortarVoz\(\);\}\)", js) is not None)
debe("al ocultarse la página, se apaga", re.search(r"document\.addEventListener\('visibilitychange',function\(\)\{if\(document\.hidden&&\(dictando\|\|esperaVoz\)\)abortarVoz\(\);\}\)", js) is not None)
m = re.search(r"function terminarVoz\(\)\{(.*?)\n", js)
fin = m.group(1) if m else ""
debe("tras soltar, un plazo de 2 s apaga el dictado que no termina", "setTimeout(" in fin and "2000" in fin and "abortarVoz()" in fin)
debe("el plazo solo actúa sobre el mismo reconocimiento", re.search(r"var r=rec;.*rec===r", fin) is not None)
sys.exit(1 if fallos else 0)
PY
r=$?
echo
if [ "$r" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
