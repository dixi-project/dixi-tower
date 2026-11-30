#!/usr/bin/env bash
# Autorrevisión del panel (src/dixi_tower/salud.py): ruta de salud, registro de
# arranques y vigilante que termina un panel colgado para que el servicio lo relance.
#
# El vigilante se prueba con un reloj y una consulta simulados; la ruta de salud y el
# registro, contra un panel real en un puerto libre y una carpeta de datos temporal.
#
#   tests/salud.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-salud.XXXXXX")"
TM_DIR="$(mktemp -d /tmp/dts.XXXXXX)"
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
export SRC T P TMUX_TMPDIR="$TM_DIR" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" \
       DIXI_TOWER_SESSION="dixi-tower-salud-$$" DIXI_TOWER_AUTO=0
unset TMUX TMUX_PANE DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_TOWER_SUPERVISED DIXI_TOWER_WATCHDOG XPC_SERVICE_NAME
mkdir -p "$T/casa" "$T/datos" "$T/proyectos"
PID=""
limpiar() { [ -n "$PID" ] && kill "$PID" 2>/dev/null; tmux kill-server 2>/dev/null; rm -rf "$T" "$TM_DIR"; }
trap limpiar EXIT
fallos=0
debe() { if eval "$2" >/dev/null 2>&1; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
espera() { local i; for i in $(seq 1 40); do eval "$1" >/dev/null 2>&1 && return 0; sleep 0.25; done; return 1; }

echo "1. Vigilante (simulado)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
import salud

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

def correr(respuestas, puede_salir=True, gracia=120.0, cada=30.0):
    """Corre el vigilante con una respuesta por vuelta. Devuelve (códigos de salida, líneas anotadas)."""
    reloj, salidas, notas, cola = [1000.0], [], [], list(respuestas)
    def dormir(s): reloj[0] += s
    def consultar():
        r = cola.pop(0)
        if isinstance(r, Exception):
            raise r
        return r
    salud.vigilar(0, consultar=consultar, salir=salidas.append, dormir=dormir, reloj=lambda: reloj[0],
                  puede_salir=puede_salir, anotar=notas.append, cada=cada, gracia=gracia, vueltas=len(respuestas))
    return salidas, notas

s, n = correr([True] * 10)
debe("si responde, ni sale ni anota", s == [] and n == [])
s, n = correr([False, False, True, False, False, True])
debe("dos fallos seguidos no bastan, y una respuesta buena reinicia la cuenta", s == [] and len(n) == 2 and "volvió" in n[0])
s, n = correr([True, True, True, True, False, False, False, True])
debe("tres fallos seguidos pasada la gracia: termina el proceso con su código", s == [salud.SALIDA_COLGADO])
debe("y deja anotado por qué", len(n) == 1 and "no responde" in n[0] and "vigilante" in n[0])
s, n = correr([False, False, False])
debe("recién arrancado no se reinicia (evita un bucle de reinicios)", s == [] and len(n) == 1 and "hace poco" in n[0])
s, n = correr([False] * 6)
debe("pasada la gracia sí termina, aunque el fallo venga de antes", s == [salud.SALIDA_COLGADO])
s, n = correr([True] * 5 + [False] * 8, puede_salir=False)
debe("sin servicio que lo relance no termina el proceso: solo avisa, una vez", s == [] and len(n) == 1 and "dixi-tower panel" in n[0])
s, n = correr([True] * 5 + [OSError("x")] * 3)
debe("una consulta que revienta cuenta como fallo", s == [salud.SALIDA_COLGADO])

debe("supervisado: lo declara DIXI_TOWER_SUPERVISED=1", salud.supervisado({"DIXI_TOWER_SUPERVISED": "1"}, padre=4242))
debe("supervisado: launchd como padre y su etiqueta (instalaciones anteriores)",
     salud.supervisado({"XPC_SERVICE_NAME": salud.ETIQUETA_LAUNCHD}, padre=1))
debe("no supervisado: la etiqueta heredada en una ventana de tmux no basta",
     not salud.supervisado({"XPC_SERVICE_NAME": salud.ETIQUETA_LAUNCHD}, padre=4242))
debe("no supervisado: sin variable ni launchd", not salud.supervisado({}, padre=1) and not salud.supervisado({}, padre=4242))
debe("el vigilante se apaga con DIXI_TOWER_WATCHDOG=0", salud.vigilante_activo({}) and not salud.vigilante_activo({"DIXI_TOWER_WATCHDOG": "0"}))
debe("la versión sale de __init__.py", salud.version() and salud.version()[0].isdigit())
debe("responde() es False si nadie escucha", salud.responde(1, espera=1) is False)
sys.exit(1 if fallos else 0)
PY

echo "2. Ruta de salud y registro (panel real)"
python3 -B "$SRC/panel.py" "$P" >> "$T/panel.log" 2>&1 &
PID=$!
espera "curl -s -o /dev/null -m 2 http://127.0.0.1:$P/api/salud" || echo "  (el panel de prueba no arrancó: $(tail -n 2 "$T/panel.log" | tr '\n' ' '))"
campo() { curl -s -m 3 "http://127.0.0.1:$P/api/salud" | python3 -c "import json,sys; print(json.load(sys.stdin).get('$1'))"; }
debe "GET /api/salud responde 200 con JSON" "[ \"\$(curl -s -o /dev/null -m 3 -w '%{http_code} %{content_type}' http://127.0.0.1:$P/api/salud)\" = '200 application/json; charset=utf-8' ]"
debe "dice ok, la versión y el pid del panel" "[ \"\$(campo ok)\" = True ] && [ \"\$(campo pid)\" = $PID ] && [ -n \"\$(campo version)\" ] && [ \"\$(campo version)\" != None ]"
debe "dice cuánto lleva encendido y que no hay servicio" "[ \"\$(campo activo_s)\" -ge 0 ] && [ \"\$(campo supervisado)\" = False ]"
debe "con Host ajeno responde 403" "[ \"\$(curl -s -o /dev/null -m 3 -w '%{http_code}' -H 'Host: evil.example' http://127.0.0.1:$P/api/salud)\" = 403 ]"
debe "no se guarda en caché" "curl -s -D - -o /dev/null -m 3 http://127.0.0.1:$P/api/salud | grep -i '^Cache-Control: no-store'"
debe "el arranque queda en el log, con fecha, versión, puerto y pid" "grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} \[panel\] arranca: versión [0-9].*puerto $P, pid $PID, sin servicio' '$T/panel.log'"
debe "doctor muestra versión, tiempo encendido y la autorrevisión" "(DIXI_TOWER_PORT=$P DIXI_TOWER_LANG=es '$AQUI/dixi-tower' doctor; true) | grep -E 'Panel — http://localhost:$P/ — versión [0-9].*encendido hace' && (DIXI_TOWER_PORT=$P DIXI_TOWER_LANG=es '$AQUI/dixi-tower' doctor; true) | grep 'Autorrevisión'"

echo "3. Puerto ocupado"
python3 -B "$SRC/panel.py" "$P" > "$T/segundo.log" 2>&1; codigo=$?
debe "un segundo panel en el mismo puerto sale con 1 y lo deja anotado" "[ $codigo = 1 ] && grep -E '\[panel\] no arranca: no se pudo abrir el puerto $P' '$T/segundo.log'"
debe "y el primero sigue respondiendo" "curl -s -o /dev/null -m 3 http://127.0.0.1:$P/api/salud"

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; else echo "$fallos fallos."; fi
exit $([ "$fallos" = 0 ] && echo 0 || echo 1)
