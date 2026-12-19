#!/usr/bin/env bash
# Avisos nativos de la app de macOS: con la app abierta, la torre le entrega los avisos de los agentes
# en vez de mostrarlos con terminal-notifier u osascript. Así nunca salen dos avisos.
#
# Contrato que fijan estas pruebas:
#   módulo  src/dixi_tower/avisos_app.py, sobre la carpeta de datos (<datos>/avisos-app/):
#             latido(home)            la app está atendiendo: crea o renueva <datos>/avisos-app/.vivo
#             latido(home, False)     la app se cierra: borra .vivo
#             atiende(home)           True si .vivo tiene menos de VIGENCIA (15 s)
#             encolar(home, titulo, texto, agente)   deja <ns>-<agente>.json para la app (escritura atómica)
#             recoger(home)           devuelve los avisos en orden, como [{agente, titulo, texto}],
#                                     y los borra; descarta los rotos, los de agente inválido y los de
#                                     más de CADUCA (10 min); como mucho 20 por llamada
#   hooks   hooks/avisos.py avisar_escritorio: si la app atiende, encola y no lanza ningún notificador;
#           si no, sigue como antes (terminal-notifier, PowerShell, notify-send u osascript)
#   panel   GET /api/avisos-app solo con Host local y la cabecera X-Dixi-App: 1 (una página web no
#           puede añadirla sin una comprobación previa que el panel no autoriza) y sin Origin ajeno;
#           si no, 403. Renueva el latido y responde {"avisos": [...]} sin caché.
#           GET /api/avisos-app?fin=1 borra el latido (la app se cierra).
#   app     la app de macOS pide permiso de avisos y solo consulta /api/avisos-app si lo tiene;
#           el clic abre el agente; al cerrarse avisa con ?fin=1
#
#   tests/avisos-app.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$AQUI/src/dixi_tower"
APP="$AQUI/apps/macos"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-avisos.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export AQUI SRC APP T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-avisos-$$" LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID DIXI_TOWER_NOTIFY
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. Cola de avisos para la app (avisos_app)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, time
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import avisos_app as a
except Exception as e:
    debe(f"existe el módulo avisos_app ({e})", False)
    sys.exit(1)
home = os.path.join(os.environ["T"], "cola")
os.makedirs(home)
vivo = os.path.join(home, "avisos-app", ".vivo")
debe("sin latido, la app no atiende", a.atiende(home) is False)
a.latido(home)
debe("latido crea avisos-app/.vivo", os.path.isfile(vivo))
debe("con latido reciente, la app atiende", a.atiende(home) is True)
debe("vigencia de 15 s", a.VIGENCIA == 15)
viejo = time.time() - 60
os.utime(vivo, (viejo, viejo))
debe("latido de hace 60 s: ya no atiende", a.atiende(home) is False)
a.latido(home)
a.latido(home, False)
debe("latido(home, False) lo borra", not os.path.exists(vivo) and a.atiende(home) is False)
a.latido(home, False)   # borrar dos veces no falla
debe("sin avisos: lista vacía", a.recoger(home) == [])

a.encolar(home, "Agent sys_SR22", "Needs your OK", "sys_SR22")
time.sleep(0.01)
a.encolar(home, "Agent sys_task", "Turn finished", "sys_task")
dirc = os.path.join(home, "avisos-app")
archivos = [n for n in os.listdir(dirc) if not n.startswith(".")]
debe("cada aviso es un archivo .json", len(archivos) == 2 and all(n.endswith(".json") for n in archivos))
debe("sin temporales a medias", not any(n.endswith(".tmp") for n in os.listdir(dirc)))
r = a.recoger(home)
debe("recoger los devuelve en orden", r == [
    {"agente": "sys_SR22", "titulo": "Agent sys_SR22", "texto": "Needs your OK"},
    {"agente": "sys_task", "titulo": "Agent sys_task", "texto": "Turn finished"}])
debe("y los borra", a.recoger(home) == [])

with open(os.path.join(dirc, "0001-roto.json"), "w") as fh:
    fh.write("{no es json")
with open(os.path.join(dirc, "0002-malo.json"), "w") as fh:
    json.dump({"agente": "../../etc", "titulo": "x", "texto": "y"}, fh)
a.encolar(home, "Old", "old", "viejo")
for n in os.listdir(dirc):
    if n.endswith("-viejo.json"):
        os.utime(os.path.join(dirc, n), (time.time() - 3600, time.time() - 3600))
a.encolar(home, "T" * 500, "x" * 2000, "largo@2")
r = a.recoger(home)
debe("descarta rotos, agentes inválidos y avisos de más de 10 min", [x["agente"] for x in r] == ["largo@2"])
debe("recorta título (120) y texto (300)", r and len(r[0]["titulo"]) <= 120 and len(r[0]["texto"]) <= 300)
debe("no deja basura en la carpeta", [n for n in os.listdir(dirc) if not n.startswith(".")] == [])
for i in range(25):
    a.encolar(home, f"t{i}", "x", f"ag{i}")
debe("como mucho 20 por llamada", len(a.recoger(home)) == 20 and len(a.recoger(home)) == 5)
sys.exit(1 if f else 0)
PY

echo "2. Hooks: con la app atendiendo no hay terminal-notifier"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, shutil, subprocess, sys
sys.path.insert(0, os.path.join(os.environ["SRC"], "hooks"))
sys.path.insert(1, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import avisos
import avisos_app
home = os.environ["DIXI_AGENTES_HOME"]
lanzados = []
subprocess.run = lambda orden, **k: lanzados.append(orden)
subprocess.Popen = lambda orden, **k: lanzados.append(orden)
shutil.which = lambda n, *a, **k: "/opt/fake/terminal-notifier" if n == "terminal-notifier" else None
avisos.avisar_escritorio("Agent x", "Turn finished", "x")
debe("sin la app: terminal-notifier como antes", lanzados and lanzados[0][0] == "/opt/fake/terminal-notifier")
debe("sin la app: nada en la cola", avisos_app.recoger(home) == [])
lanzados.clear()
avisos_app.latido(home)
avisos.avisar_escritorio("Agent x", "Needs you", "x")
debe("con la app: ningún notificador", lanzados == [])
debe("con la app: el aviso queda en la cola", avisos_app.recoger(home) == [{"agente": "x", "titulo": "Agent x", "texto": "Needs you"}])
avisos_app.latido(home, False)
avisos.avisar_escritorio("Agent x", "Again", "x")
debe("la app se cerró: vuelve terminal-notifier", len(lanzados) == 1)
sys.exit(1 if f else 0)
PY

echo "3. GET /api/avisos-app"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, threading, urllib.request
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import panel, avisos_app
from http.server import ThreadingHTTPServer
home = panel.HOME_AG
srv = ThreadingHTTPServer(("127.0.0.1", 0), panel.Manejador)
panel.PUERTO = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
def pedir(ruta="/api/avisos-app", cab=None):
    r = urllib.request.Request(f"http://127.0.0.1:{panel.PUERTO}{ruta}")
    for k, v in (cab or {}).items():
        r.add_header(k, v)
    try:
        with urllib.request.urlopen(r, timeout=5) as resp:
            return resp.status, resp.headers, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, b""
APPC = {"X-Dixi-App": "1"}
avisos_app.encolar(home, "Agent a", "Needs you", "a")
st, _, _ = pedir()
debe("sin la cabecera X-Dixi-App → 403", st == 403)
debe("y no marca a la app como atendiendo", avisos_app.atiende(home) is False)
st, _, _ = pedir(cab=dict(APPC, Host="evil.example"))
debe("Host ajeno → 403", st == 403)
st, _, _ = pedir(cab=dict(APPC, Origin="https://evil.example"))
debe("Origin ajeno → 403", st == 403)
debe("los 403 no vacían la cola", os.listdir(os.path.join(home, "avisos-app")) != [])
st, cab, cuerpo = pedir(cab=APPC)
debe("con la cabecera → 200 JSON", st == 200 and cab.get("Content-Type", "").startswith("application/json"))
debe("sin caché", "no-store" in cab.get("Cache-Control", ""))
try:
    d = json.loads(cuerpo)
except Exception:
    d = {}
debe("entrega los avisos en cola", d.get("avisos") == [{"agente": "a", "titulo": "Agent a", "texto": "Needs you"}])
debe("renueva el latido", avisos_app.atiende(home) is True)
st, _, cuerpo = pedir(cab=APPC)
debe("la segunda vez, sin avisos", st == 200 and json.loads(cuerpo or b"{}").get("avisos") == [])
st, _, _ = pedir("/api/avisos-app?fin=1", APPC)
debe("?fin=1 → 200 y la app deja de atender", st == 200 and avisos_app.atiende(home) is False)
srv.shutdown()
sys.exit(1 if f else 0)
PY

echo "4. App de macOS"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import glob, os, re, sys
APP = os.environ["APP"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
app = "\n".join(open(p, encoding="utf-8").read() for p in glob.glob(os.path.join(APP, "Sources", "DixiTower", "*.swift")))
nucleo = open(os.path.join(APP, "Sources", "DixiTowerCore", "Nucleo.swift"), encoding="utf-8").read()
debe("usa UserNotifications", "import UserNotifications" in app and "UNUserNotificationCenter" in app)
debe("pide permiso de avisos", "requestAuthorization" in app)
debe("solo consulta la cola con permiso", "getNotificationSettings" in app or "notificationSettings" in app)
debe("el clic abre el agente", "didReceive" in app and "comenzar(agente:" in app)
debe("al cerrarse avisa al panel", "applicationWillTerminate" in app and "finAvisosApp" in app)
debe("cabecera X-Dixi-App en el núcleo", '"X-Dixi-App"' in nucleo)
debe("ruta /api/avisos-app en el núcleo", "/api/avisos-app" in nucleo)
sys.exit(1 if f else 0)
PY

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
