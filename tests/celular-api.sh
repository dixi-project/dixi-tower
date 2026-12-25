#!/usr/bin/env bash
# Celular, entrega 1b: el resto de la API de la puerta móvil, para manejar un agente desde el celular.
#
# Contrato que fijan estas pruebas (sobre el de tests/celular.sh):
#   puerta  crear_manejador(home, agentes, puerto, servicios) y Puerta(..., servicios=...), donde
#           servicios es un dict de funciones que pone el panel (la puerta sigue sin importarlo):
#             ficha(agente) -> dict | None      consola(agente) -> texto | None (None: sin ventana viva)
#             accion(datos) -> (código, mensaje)   pr(agente) -> (código, dict)
#           Rutas nuevas bajo /m/api/v1/, todas con credencial de dispositivo:
#             GET  agentes/<n>             {"agente": {...}}                         permiso ver
#             GET  agentes/<n>/consola     {"texto", "marca", "viva"}                permiso ver
#                    ?desde=<marca>        304 si no cambió
#                    &espera=<s>           espera el cambio hasta ESPERA_MAX (25 s): sondeo largo
#             POST agentes/<n>/texto       {"texto"}  (hasta 8000 caracteres)        permiso escribir
#             POST agentes/<n>/tecla       {"tecla"}                                 permiso escribir
#             POST agentes/<n>/detener · reanudar                                    permiso controlar
#             GET  agentes/<n>/pr          {"pr": {...} | null}                      permiso pr
#           Al panel solo le llegan las claves que arma la puerta: nunca las del cuerpo del celular.
#           Con cookie, las escrituras exigen Origin propio. Cada escritura queda en celular.log
#           con el dispositivo, la acción y el agente; nunca el texto.
#   panel   servicios_movil() devuelve esas cuatro funciones sobre tmux, git y gh; la consola va
#           sin secuencias de color y la ficha sin rutas del disco
#
#   tests/celular-api.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$AQUI/src/dixi_tower"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-celapi.XXXXXX")"
T="$(cd "$T" && pwd -P)"
SES="dixi-tower-celapi-$$"
export AQUI SRC T SES HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="$SES" LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID DIXI_TOWER_MOBILE_HOSTS DIXI_TOWER_MOBILE_PORT DIXI_TOWER_MOBILE
trap 'tmux kill-session -t "$SES" 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. Rutas, permisos y sondeo largo (con servicios simulados)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, threading, time, urllib.error, urllib.request
from http.server import ThreadingHTTPServer
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import celular, puerta
home = os.path.join(os.environ["T"], "http")
os.makedirs(home)
AGENTES = [{"agente": "demo", "apodo": "Demo", "proyecto": "demo", "viva": True, "estado": "te_necesita", "titulo": "t", "tarea": "libre",
            "rama": "agente/x", "worktree": "/Users/alguien/wt", "motor": "claude", "modelo": "m", "edad": 5},
           {"agente": "demo@2", "apodo": "", "proyecto": "demo", "viva": False, "estado": "cerrado", "titulo": "", "tarea": "", "rama": "",
            "worktree": "", "motor": "claude", "modelo": "", "edad": 9}]
pantalla = {"demo": "\x1b[1mhola\x1b[0m\nlínea 2"}
recibido = []
def accion(datos):
    recibido.append(datos)
    if datos.get("tecla") == "F5":
        return 400, "tecla no permitida"
    if datos.get("proyecto") == "demo@2" and not datos.get("reanudar"):
        return 404, "sin ventana"
    if datos.get("texto") == "choca":
        return 409, "ocupado"
    return 200, "hecho"
PR = {"pr": {"numero": 7, "titulo": "Arreglo", "estado": "OPEN", "checks": [{"nombre": "CI", "estado": "ok"}]}}
servicios = {
    "ficha": lambda ag: {"agente": ag, "rama": "agente/x", "commits": 3, "sin_commit": 1, "worktree": "/Users/alguien/wt"} if ag == "demo" else None,
    "consola": lambda ag: pantalla.get(ag),
    "accion": accion,
    "pr": lambda ag: (200, PR) if ag == "demo" else (503, {"clave": "pr_sin_gh"}),
}
try:
    clase = puerta.crear_manejador(home, lambda: AGENTES, 0, servicios)
except TypeError as e:
    debe(f"crear_manejador acepta los servicios ({e})", False)
    sys.exit(1)
srv = ThreadingHTTPServer(("127.0.0.1", 0), clase)
P = srv.server_address[1]
clase.puerto = P
threading.Thread(target=srv.serve_forever, daemon=True).start()
LOCAL = f"127.0.0.1:{P}"
def pide(ruta, metodo="GET", cuerpo=None, cab=None, t=10):
    datos = json.dumps(cuerpo).encode() if isinstance(cuerpo, (dict, list)) else cuerpo
    r = urllib.request.Request(f"http://127.0.0.1:{P}/m/api/v1/{ruta}", data=datos, method=metodo)
    for k, v in (cab or {}).items():
        r.add_header(k, v)
    try:
        with urllib.request.urlopen(r, timeout=t) as resp:
            return resp.status, resp.read().decode(), resp.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers
def error(t):
    try:
        return json.loads(t[1]).get("error")
    except Exception:
        return None
def ligar(nombre, cookie=False):
    r = pide("emparejar", "POST", {"codigo": celular.nuevo_codigo(home), "nombre": nombre, "portador": not cookie})
    if cookie:
        return {"Cookie": r[2].get("Set-Cookie", "").split(";")[0]}, json.loads(r[1])["dispositivo"]["id"]
    d = json.loads(r[1])
    return {"Authorization": "Bearer " + d["credencial"]}, d["dispositivo"]["id"]
B, ID = ligar("bearer")

debe("espera máxima del sondeo: 25 s", getattr(puerta, "ESPERA_MAX", None) == 25)
for ruta in ("agentes/demo", "agentes/demo/consola", "agentes/demo/pr"):
    debe(f"GET {ruta} sin credencial: 401", pide(ruta)[0] == 401)
for ruta in ("texto", "tecla", "detener", "reanudar"):
    debe(f"POST {ruta} sin credencial: 401", pide(f"agentes/demo/{ruta}", "POST", {"texto": "x", "tecla": "Enter"})[0] == 401)
debe("sin credencial no llega nada al panel", recibido == [])

# Ficha
r = pide("agentes/demo", cab=B)
fi = json.loads(r[1]).get("agente", {}) if r[0] == 200 else {}
debe("ficha: 200 con rama y commits", r[0] == 200 and fi.get("rama") == "agente/x" and fi.get("commits") == 3 and fi.get("sin_commit") == 1)
debe("ficha: sin rutas del disco", "worktree" not in fi and "/Users/alguien" not in r[1])
r = pide("agentes/noexiste", cab=B)
debe("agente desconocido: 404 con clave", r[0] == 404 and error(r) == "agente_desconocido")
debe("nombre raro: 404", pide("agentes/..%2F..%2Fetc", cab=B)[0] == 404 and pide("agentes/a%20b/consola", cab=B)[0] == 404)
debe("ruta de más: 404", error(pide("agentes/demo/consola/otra", cab=B)) == "no_encontrado" and error(pide("agentes/demo/shell", cab=B)) == "no_encontrado")

# Consola
r = pide("agentes/demo/consola", cab=B)
co = json.loads(r[1]) if r[0] == 200 else {}
debe("consola: texto, marca y viva", r[0] == 200 and co.get("texto") == pantalla["demo"] and co.get("viva") is True and isinstance(co.get("marca"), str) and len(co["marca"]) >= 8)
marca = co.get("marca", "")
r = pide(f"agentes/demo/consola?desde={marca}", cab=B)
debe("consola sin cambios: 304 sin cuerpo", r[0] == 304 and r[1] == "")
debe("consola con una marca vieja: 200", pide("agentes/demo/consola?desde=otra", cab=B)[0] == 200)
r = pide("agentes/demo%402/consola", cab=B)
co2 = json.loads(r[1]) if r[0] == 200 else {}
debe("agente sin ventana (y con @ en el nombre): viva false y texto vacío", r[0] == 200 and co2.get("viva") is False and co2.get("texto") == "")
t0 = time.time()
r = pide(f"agentes/demo/consola?desde={marca}&espera=1", cab=B)
debe("sondeo largo sin cambios: espera y responde 304", r[0] == 304 and 0.8 <= time.time() - t0 < 4)
def cambia():
    time.sleep(0.7); pantalla["demo"] = "hola\nlínea 2\nnueva"
threading.Thread(target=cambia, daemon=True).start()
t0 = time.time()
r = pide(f"agentes/demo/consola?desde={marca}&espera=20", cab=B, t=25)
tardo = time.time() - t0
co = json.loads(r[1]) if r[0] == 200 else {}
debe("sondeo largo: responde en cuanto cambia", r[0] == 200 and co.get("texto", "").endswith("nueva") and 0.5 <= tardo < 6 and co.get("marca") != marca)
t0 = time.time()
r = pide(f"agentes/demo/consola?desde={co.get('marca')}&espera=abc", cab=B)
debe("espera inválida: no espera", r[0] == 304 and time.time() - t0 < 1)

# Escrituras
recibido.clear()
r = pide("agentes/demo/texto", "POST", {"texto": "sigue con la tarea", "shell": "rm -rf x", "lanzar": True, "guardar_config": True, "proyecto": "otro", "explorar": True}, B)
debe("texto: 200 ok", r[0] == 200 and json.loads(r[1]).get("ok") is True)
debe("al panel solo le llegan proyecto y texto", recibido == [{"proyecto": "demo", "texto": "sigue con la tarea"}])
recibido.clear()
malos = [pide("agentes/demo/texto", "POST", c, B)[0] for c in ({"texto": ""}, {"texto": "   "}, {"texto": 5}, {}, {"texto": "x" * 8001})]
debe("texto vacío, no texto o de más de 8000: 400", malos == [400] * 5 and recibido == [])
debe("texto de 8000 caracteres: entra", pide("agentes/demo/texto", "POST", {"texto": "ñ" * 8000}, B)[0] == 200)
debe("cuerpo enorme: 413", pide("agentes/demo/texto", "POST", b'{"texto":"' + b"x" * 70000 + b'"}', B)[0] == 413)
r = pide("agentes/demo/texto", "POST", {"texto": "choca"}, B)
debe("conflicto del panel: 409 con clave y detalle", r[0] == 409 and error(r) == "conflicto" and json.loads(r[1]).get("detalle") == "ocupado")
recibido.clear()
r = pide("agentes/demo/tecla", "POST", {"tecla": "Enter", "texto": "colado"}, B)
debe("tecla: 200 y solo proyecto y tecla", r[0] == 200 and recibido == [{"proyecto": "demo", "tecla": "Enter"}])
r = pide("agentes/demo/tecla", "POST", {"tecla": "F5"}, B)
debe("tecla no permitida: 400 con clave", r[0] == 400 and error(r) == "peticion")
debe("tecla que no es texto: 400", pide("agentes/demo/tecla", "POST", {"tecla": ["Enter"]}, B)[0] == 400)
recibido.clear()
r = pide("agentes/demo/detener", "POST", {}, B)
debe("detener: 200 y solo proyecto y detener", r[0] == 200 and recibido == [{"proyecto": "demo", "detener": True}])
recibido.clear()
r = pide("agentes/demo%402/reanudar", "POST", None, B)
debe("reanudar sin cuerpo: 200", r[0] == 200 and recibido == [{"proyecto": "demo@2", "reanudar": True}])
r = pide("agentes/demo%402/texto", "POST", {"texto": "hola"}, B)
debe("escribir a un agente sin ventana: 404 con clave", r[0] == 404 and error(r) == "agente_sin_ventana")
debe("POST a una ruta de lectura: 404", pide("agentes/demo/consola", "POST", {}, B)[0] == 404 and pide("agentes/demo/eliminar", "POST", {}, B)[0] == 404)

# PR
r = pide("agentes/demo/pr", cab=B)
debe("pr: 200 con el PR y sus checks", r[0] == 200 and json.loads(r[1]) == PR)
r = pide("agentes/demo%402/pr", cab=B)
debe("pr sin gh: 503 con su clave", r[0] == 503 and error(r) == "pr_sin_gh")

# Registro
log = open(os.path.join(home, "celular.log"), encoding="utf-8").read()
debe("el registro anota acción y agente", all(f"\t{a}\tdemo" in log for a in ("texto", "tecla", "detener")) and "\treanudar\tdemo@2" in log)
debe("el registro no guarda el texto", "sigue con la tarea" not in log and "ñññ" not in log)
debe("las lecturas no se registran", "consola" not in log and "\tpr\t" not in log)

# Permisos
celular.permisos(home, ID, {"escribir": False})
recibido.clear()
debe("sin permiso de escribir: 403 en texto y tecla", error(pide("agentes/demo/texto", "POST", {"texto": "x"}, B)) == "sin_permiso"
     and error(pide("agentes/demo/tecla", "POST", {"tecla": "Enter"}, B)) == "sin_permiso" and recibido == [])
debe("pero puede detener y leer", pide("agentes/demo/detener", "POST", {}, B)[0] == 200 and pide("agentes/demo/consola", cab=B)[0] == 200)
celular.permisos(home, ID, {"escribir": True, "controlar": False, "pr": False})
debe("sin permiso de controlar: 403 en detener y reanudar", error(pide("agentes/demo/detener", "POST", {}, B)) == "sin_permiso" and error(pide("agentes/demo/reanudar", "POST", {}, B)) == "sin_permiso")
debe("sin permiso de pr: 403", error(pide("agentes/demo/pr", cab=B)) == "sin_permiso")
celular.permisos(home, ID, {"controlar": True, "pr": True, "ver": False})
debe("sin permiso de ver: 403 en ficha y consola", error(pide("agentes/demo", cab=B)) == "sin_permiso" and error(pide("agentes/demo/consola", cab=B)) == "sin_permiso")
celular.permisos(home, ID, {"ver": True})

# Cookie y Origin
C, _ = ligar("navegador", cookie=True)
recibido.clear()
r = pide("agentes/demo/texto", "POST", {"texto": "x"}, C)
debe("con cookie y sin Origin: 403", r[0] == 403 and error(r) == "origen" and recibido == [])
debe("con cookie y Origin ajeno: 403", error(pide("agentes/demo/texto", "POST", {"texto": "x"}, dict(C, Origin="https://malo.example.com"))) == "origen")
debe("con cookie y Origin propio: entra", pide("agentes/demo/texto", "POST", {"texto": "x"}, dict(C, Origin=f"http://{LOCAL}"))[0] == 200)
debe("con Bearer y Origin ajeno: 403", error(pide("agentes/demo/texto", "POST", {"texto": "x"}, dict(B, Origin="https://malo.example.com"))) == "origen")
debe("las lecturas con cookie no piden Origin", pide("agentes/demo/consola", cab=C)[0] == 200)

# Sin servicios (como en la entrega 1a): las rutas nuevas no revientan
viejo = ThreadingHTTPServer(("127.0.0.1", 0), puerta.crear_manejador(home, lambda: AGENTES, 0))
viejo.RequestHandlerClass.puerto = viejo.server_address[1]
threading.Thread(target=viejo.serve_forever, daemon=True).start()
r = urllib.request.Request(f"http://127.0.0.1:{viejo.server_address[1]}/m/api/v1/agentes/demo/consola", headers=B)
try:
    codigo = urllib.request.urlopen(r, timeout=5).status
except urllib.error.HTTPError as e:
    codigo = e.code
debe("sin servicios: 503", codigo == 503)
fp = open(os.path.join(os.environ["SRC"], "puerta.py"), encoding="utf-8").read()
debe("la puerta sigue sin importar el panel", "import panel" not in fp and "from panel" not in fp)
srv.shutdown(); viejo.shutdown()
sys.exit(1 if f else 0)
PY

echo "2. Contra una torre de prueba con tmux"
if ! command -v tmux >/dev/null; then
  echo "  (sin tmux: se salta)"
else
tmux new-session -d -s "$SES" -x 200 -y 50 -n demo -- env PS1='$ ' bash --norc --noprofile
mkdir -p "$T/wt"
git -C "$T/wt" init -q 2>/dev/null
printf '{"proyecto": "demo", "estado": "trabajando", "actualizado": %s, "worktree": "%s", "rama": "agente/demo", "tarea": "libre", "titulo": "Demo"}\n' "$(date +%s)" "$T/wt" > "$T/datos/estado/demo.json"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, threading, time, urllib.error, urllib.request
from http.server import ThreadingHTTPServer
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import panel, celular, puerta
home = panel.HOME_AG
try:
    servicios = panel.servicios_movil()
except Exception as e:
    debe(f"panel.servicios_movil() ({e})", False)
    sys.exit(1)
debe("el panel da las cuatro funciones", set(servicios) >= {"ficha", "consola", "accion", "pr"})
srv = ThreadingHTTPServer(("127.0.0.1", 0), puerta.crear_manejador(home, panel.ligero, 0, servicios))
P = srv.server_address[1]
srv.RequestHandlerClass.puerto = P
threading.Thread(target=srv.serve_forever, daemon=True).start()
cred, disp = celular.canjear(home, celular.nuevo_codigo(home), "tmux")
B = {"Authorization": f"Bearer {cred}"}
def pide(ruta, metodo="GET", cuerpo=None, t=15):
    datos = json.dumps(cuerpo).encode() if cuerpo is not None else None
    r = urllib.request.Request(f"http://127.0.0.1:{P}/m/api/v1/{ruta}", data=datos, method=metodo, headers=B)
    try:
        with urllib.request.urlopen(r, timeout=t) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
r = pide("agentes")
debe("la lista trae el agente vivo", r[0] == 200 and [(a["agente"], a["viva"]) for a in json.loads(r[1])["agentes"]] == [("demo", True)])
r = pide("agentes/demo")
fi = json.loads(r[1]).get("agente", {}) if r[0] == 200 else {}
debe("ficha real: rama, tarea y contadores", fi.get("rama") == "agente/demo" and fi.get("tarea") == "libre" and isinstance(fi.get("sin_commit"), int) and "commits" in fi)
debe("ficha real: sin la ruta del worktree", os.environ["T"] not in r[1])
r = pide("agentes/demo/consola")
co = json.loads(r[1]) if r[0] == 200 else {}
debe("consola real: viva", r[0] == 200 and co.get("viva") is True)
r = pide("agentes/demo/texto", "POST", {"texto": "printf 'hola-%s\\n' $((40+2))"})
debe("texto: 200", r[0] == 200)
r = pide(f"agentes/demo/consola?desde={co.get('marca', '')}&espera=10")
texto = json.loads(r[1]).get("texto", "") if r[0] == 200 else ""
fin = time.time() + 8
while "hola-42" not in texto and time.time() < fin:
    time.sleep(0.4)
    texto = json.loads(pide("agentes/demo/consola")[1]).get("texto", "")
debe("lo escrito desde el celular se ejecutó en la consola", "hola-42" in texto)
debe("la consola viaja sin secuencias de color", "\x1b" not in texto)
debe("tecla Enter: 200", pide("agentes/demo/tecla", "POST", {"tecla": "Enter"})[0] == 200)
debe("tecla fuera de la lista del panel: 400", pide("agentes/demo/tecla", "POST", {"tecla": "F5"})[0] == 400)
r = pide("agentes/demo/pr")
debe("pr: responde sin reventar (sin PR, sin gh o con error de gh)", r[0] in (200, 502, 503) and r[1].startswith("{"))
r = pide("agentes/demo/detener", "POST", {})
debe("detener: 200", r[0] == 200)
fin = time.time() + 8
viva = True
while viva and time.time() < fin:
    time.sleep(0.4)
    viva = json.loads(pide("agentes/demo/consola")[1]).get("viva")
debe("tras detener, la consola ya no está viva", viva is False)
debe("escribir a un agente detenido: 404", pide("agentes/demo/texto", "POST", {"texto": "x"})[0] == 404)
fuente = open(os.path.join(os.environ["SRC"], "panel.py"), encoding="utf-8").read()
debe("el panel pasa los servicios a la puerta", "servicios=servicios_movil()" in fuente)
srv.shutdown()
sys.exit(1 if f else 0)
PY
fi

echo "3. CI y registro de cambios"
debe() { if [ "$2" = 1 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
debe "la CI corre estas pruebas" "$(grep -q 'tests/celular-api.sh' "$AQUI/.github/workflows/ci.yml" && echo 1 || echo 0)"
debe "el CHANGELOG lo anota" "$(sed -n '/## \[Sin publicar\]/,/^## \[[0-9]/p' "$AQUI/CHANGELOG.md" | grep -q 'consola' && echo 1 || echo 0)"

echo
if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "Fallaron $fallos bloques o comprobaciones."; exit 1; fi
