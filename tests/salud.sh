#!/usr/bin/env bash
# Autorrevisión del panel (src/dixi_tower/salud.py): ruta de salud, registro de
# arranques, vigilante que termina un panel colgado para que el servicio lo relance
# y rotación de panel.log.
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

echo "4. Rotación de panel.log (simulada)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys, tempfile
sys.path.insert(0, os.environ["SRC"])
import salud

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

d = tempfile.mkdtemp(dir=os.environ["T"])
log = os.path.join(d, "panel.log")
leer = lambda r: open(r, encoding="utf-8").read() if os.path.exists(r) else None

debe("sin archivo no hace nada", salud.rotar(log, tope=10, copias=3) is False and not os.path.exists(log))
open(log, "w").write("corto\n")
debe("bajo el tope no rota", salud.rotar(log, tope=100, copias=3) is False and leer(log) == "corto\n" and not os.path.exists(log + ".1"))

open(log, "w").write("A" * 50 + "\n")
inodo = os.stat(log).st_ino
debe("pasado el tope rota", salud.rotar(log, tope=10, copias=3) is True)
debe("lo anterior queda en panel.log.1", leer(log + ".1") == "A" * 50 + "\n")
debe("panel.log queda vacío y es el mismo archivo (el servicio sigue escribiendo en él)",
     leer(log) == "" and os.stat(log).st_ino == inodo)

for letra in "BCDE":
    open(log, "w").write(letra * 50 + "\n")
    salud.rotar(log, tope=10, copias=3)
debe("guarda solo las copias pedidas, la más reciente en .1",
     leer(log + ".1").startswith("E") and leer(log + ".2").startswith("D") and leer(log + ".3").startswith("C")
     and not os.path.exists(log + ".4"))

escritor = open(log, "a", encoding="utf-8")
escritor.write("X" * 50 + "\n"); escritor.flush()
salud.rotar(log, tope=10, copias=3)
escritor.write("después\n"); escritor.flush(); escritor.close()
debe("quien escribe en modo añadir sigue al principio, sin huecos", leer(log) == "después\n")

debe("un error de disco no revienta: devuelve False", salud.rotar(os.path.join(d, "no", "existe.log"), tope=0) is False)

llamadas, dormidos = [], []
salud.mantener_log(log, cada=3600, dormir=dormidos.append, rotar=lambda r: llamadas.append(r), vueltas=3)
debe("mantener_log revisa el log cada hora", llamadas == [log] * 3 and dormidos == [3600] * 3)
def revienta(r): raise OSError("x")
salud.mantener_log(log, dormir=lambda s: None, rotar=revienta, vueltas=2)
debe("y un fallo al rotar no detiene el hilo", True)
debe("el tope por omisión es 1 MiB con 3 copias", salud.TOPE_LOG == 1024 * 1024 and salud.COPIAS_LOG == 3)
sys.exit(1 if fallos else 0)
PY

echo "5. Rotación al arrancar (panel real)"
P2=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
python3 -c "open('$T/datos/panel.log', 'w').write('viejo\\n' * 200000)"
python3 -B "$SRC/panel.py" "$P2" >> "$T/datos/panel.log" 2>&1 &
PID2=$!
# El runner de macOS de la CI es lento: se espera hasta 60 s a que el panel responda y anote su arranque.
for i in $(seq 1 240); do
  curl -s -o /dev/null -m 2 "http://127.0.0.1:$P2/api/salud" && grep -q "arranca:.*puerto $P2" "$T/datos/panel.log" && break
  sleep 0.25
done
grep -q "arranca:.*puerto $P2" "$T/datos/panel.log" || echo "  (el panel de prueba no anotó su arranque: $(tail -c 300 "$T/datos/panel.log" | tr '\n' ' '); copias: $(ls "$T/datos" | tr '\n' ' '))"
debe "un panel.log de más de 1 MiB pasa a panel.log.1 al arrancar" "[ \"\$(head -n 1 '$T/datos/panel.log.1')\" = viejo ]"
debe "y el nuevo panel.log empieza por el arranque" "head -n 1 '$T/datos/panel.log' | grep -E '\\[panel\\] arranca: .*puerto $P2'"
debe "el nuevo panel.log ya no trae lo viejo" "! grep -q '^viejo' '$T/datos/panel.log'"
kill "$PID2" 2>/dev/null

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; else echo "$fallos fallos."; fi
exit $([ "$fallos" = 0 ] && echo 0 || echo 1)
