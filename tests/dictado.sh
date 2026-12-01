#!/usr/bin/env bash
# Dictado: elegir el micrófono y avisar cuando no llega audio.
#
# Caso real: Chrome tenía como micrófono predeterminado el de un iPhone (Continuidad) que no
# entregaba audio. El reconocimiento arrancaba y terminaba al instante, sin `audiostart`, y el
# panel no decía nada. Con la pista del micrófono integrado, el mismo reconocimiento sí oía.
#
# No usa tmux ni el panel HTTP: inspecciona panel.pagina(), panel.JS y panel.CAT.
#
# Contrato que fijan estas pruebas:
#   html     la pestaña Agentes de Configuración trae <select id="aj-mic"> (con la opción vacía
#            «predeterminado del navegador») y su ayuda; #ayuda-dictado trae data-sinaudio
#   JS       guarda la elección en localStorage 'torre.mic' (de este navegador, no del servidor);
#            lista los micrófonos con enumerateDevices; abre el elegido con getUserMedia y
#            deviceId exact y se lo pasa a rec.start(pista), con respaldo a rec.start() si el
#            navegador no acepta una pista; libera la pista al terminar; marca onaudiostart y,
#            si la sesión termina sola sin audio, muestra data-sinaudio
#   claves   mic_label, mic_predeterminado, mic_ayuda, dictado_sin_audio en los 5 idiomas
#
#   tests/dictado.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-dictado.XXXXXX")"
export SRC PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-dictado-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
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

IDIOMAS = ("es", "en", "pt", "fr", "de")
CLAVES = ("mic_label", "mic_predeterminado", "mic_ayuda", "dictado_sin_audio")

print("1. Configuración › Agentes")
for i in IDIOMAS:
    h = panel.pagina(i)
    ini = h.index('id="pan-agentes"')
    agentes = h[ini:h.index('role="tabpanel"', ini + 10)]
    sel = re.search(r'<select id="aj-mic"[^>]*>(.*?)</select>', agentes, re.S)
    if not (sel and re.search(r'<option value="">[^<]+</option>', sel.group(1))):
        debe("/%s/ #aj-mic con la opción del predeterminado" % i, False)
    if 'id="aj-mic-ayuda"' not in agentes:
        debe("/%s/ ayuda del micrófono" % i, False)
    m = re.search(r'<p[^>]*id="ayuda-dictado"[^>]*>', h)
    if not (m and 'data-sinaudio="' in m.group(0)):
        debe("/%s/ #ayuda-dictado con data-sinaudio" % i, False)
debe("selector de micrófono y aviso sin audio en los 5 idiomas", fallos == 0)

print("2. Textos")
antes = fallos
es = panel.CAT["es"]
for i in IDIOMAS:
    for k in CLAVES:
        v = panel.CAT[i].get(k)
        if not v or (i != "es" and v == es.get(k)):
            debe("/%s/ clave %s propia" % (i, k), False)
debe("las 4 claves nuevas, traducidas en los 5 idiomas", fallos == antes)

print("3. JS")
js = panel.JS
debe("guarda la elección en este navegador ('torre.mic')", "localStorage.getItem('torre.mic')" in js and "localStorage.setItem('torre.mic'" in js)
debe("lista los micrófonos con enumerateDevices", "enumerateDevices()" in js and "audioinput" in js)
debe("abre el elegido con deviceId exact", re.search(r"getUserMedia\(\{audio:\{deviceId:\{exact:", js) is not None)
debe("pasa la pista al reconocimiento, con respaldo a rec.start()",
     re.search(r"rec\.start\(pista\)", js) is not None and re.search(r"catch\(e\)\{\s*rec\.start\(\)", js) is not None)
debe("libera la pista al terminar", re.search(r"getTracks\(\)\.forEach\(function\(x\)\{x\.stop\(\);\}\)", js) is not None)
debe("marca cuándo llega audio", "rec.onaudiostart=" in js)
debe("si termina sola sin audio, avisa con data-sinaudio", "dataset.sinaudio" in js and "oyo" in js)
debe("el aviso de permiso sigue", "dataset.permiso" in js)
sys.exit(1 if fallos else 0)
PY
r=$?
echo
if [ "$r" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
