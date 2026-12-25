#!/usr/bin/env bash
# Celular, entrega 1a: dispositivos ligados, código de emparejamiento y la «puerta móvil»,
# un segundo oyente separado del panel de escritorio (plan en docs/movil.md).
#
# Contrato que fijan estas pruebas:
#   módulo  src/dixi_tower/celular.py, sobre la carpeta de datos (<datos>/dispositivos.json, modo 0600):
#             nuevo_codigo(home)              código de un solo uso (128 bits), vale VIGENCIA_CODIGO (300 s)
#                                             y admite INTENTOS (5) fallos; uno nuevo anula el anterior
#             canjear(home, codigo, nombre)   -> (credencial, dispositivo); lanza celular.Error(clave) con
#                                             codigo_invalido, codigo_caducado o demasiados_dispositivos
#             autenticar(home, credencial)    -> dispositivo o None
#             listar(home)                    dispositivos sin su hash
#             revocar(home, id)               True si existía; efecto inmediato
#             permisos(home, id, cambios)     cambia permisos conocidos (booleanos)
#             permite(dispositivo, permiso)   integrar es False por defecto; no existen shell ni archivos
#             activa(home)                    hay dispositivos o un código vigente: la puerta debe estar encendida
#             registrar(home, disp, accion, agente)   una línea en <datos>/celular.log
#           En disco solo queda el SHA-256 de la credencial y del código, nunca su valor.
#   módulo  src/dixi_tower/puerta.py:
#             crear_manejador(home, agentes, puerto)   manejador HTTP que solo sirve /m/…
#             Puerta(home, agentes, puerto).sincronizar()   enciende o apaga el oyente según celular.activa
#             hosts(home, puerto)             Host permitidos: localhost, 127.0.0.1 y los configurados
#           POST /m/api/v1/emparejar {codigo, nombre, portador}  -> cookie HttpOnly; Secure; SameSite=Strict
#                                             (o la credencial en el cuerpo si portador es true)
#           GET  /m/api/v1/sesion             dispositivo y permisos
#           GET  /m/api/v1/agentes            lista ligera, sin rutas del disco
#           Errores en JSON con una clave de catálogo: {"error": "<clave>"}
#   panel   arranca el bucle de la puerta (apagada si no hay nada ligado). La credencial del celular
#           no abre nada en el panel de escritorio, y la puerta solo acepta credenciales de dispositivo
#   CLI     dixi-tower celular ligar | lista | quitar <id>   (phone pair | list | remove)
#
#   tests/celular.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$AQUI/src/dixi_tower"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-celular.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export AQUI SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-celular-$$" LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID DIXI_TOWER_MOBILE_HOSTS DIXI_TOWER_MOBILE_PORT DIXI_TOWER_MOBILE
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. Dispositivos y código de emparejamiento (celular)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import hashlib, json, os, stat, sys, time
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import celular as c
except Exception as e:
    debe(f"existe el módulo celular ({e})", False)
    sys.exit(1)
home = os.path.join(os.environ["T"], "unidad")
os.makedirs(home)
ruta = os.path.join(home, "dispositivos.json")
def clave(fn, *a, **k):
    try:
        fn(*a, **k)
    except c.Error as e:
        return e.clave
    return None

debe("constantes del plan", (c.VIGENCIA_CODIGO, c.INTENTOS, c.MAX_DISPOSITIVOS) == (300, 5, 10))
debe("sin nada ligado, la puerta no hace falta", c.activa(home) is False and c.listar(home) == [])
debe("sin código, canjear dice caducado", clave(c.canjear, home, "x" * 22) == "codigo_caducado")

cod = c.nuevo_codigo(home)
debe("código de 128 bits o más", isinstance(cod, str) and len(cod) >= 22)
debe("con un código vigente, la puerta se enciende", c.activa(home) is True)
debe("archivo con permisos 0600", stat.S_IMODE(os.stat(ruta).st_mode) == 0o600)
crudo = open(ruta, encoding="utf-8").read()
debe("el código no queda en claro en disco", cod not in crudo and hashlib.sha256(cod.encode()).hexdigest() in crudo)

debe("un código equivocado se rechaza", clave(c.canjear, home, "no-es-el-codigo-000000") == "codigo_invalido")
cred, disp = c.canjear(home, cod, "  iPhone de prueba  ")
debe("canjear devuelve la credencial (256 bits)", isinstance(cred, str) and len(cred) >= 43)
debe("y el dispositivo, con nombre limpio", disp["nombre"] == "iPhone de prueba" and len(disp["id"]) >= 8)
debe("el dispositivo no lleva el hash", "hash" not in disp and "credencial" not in disp)
crudo = open(ruta, encoding="utf-8").read()
debe("en disco, solo el SHA-256 de la credencial", cred not in crudo and hashlib.sha256(cred.encode()).hexdigest() in crudo)
debe("sigue con 0600 tras escribir", stat.S_IMODE(os.stat(ruta).st_mode) == 0o600)
debe("el código es de un solo uso", clave(c.canjear, home, cod) == "codigo_caducado")
debe("sin temporales a medias", not any(n.endswith(".tmp") for n in os.listdir(home)))

a = c.autenticar(home, cred)
debe("autenticar reconoce la credencial", a is not None and a["id"] == disp["id"])
debe("y rechaza otra, la vacía y la que no es texto", c.autenticar(home, cred + "x") is None and c.autenticar(home, "") is None and c.autenticar(home, None) is None)
debe("listar no expone el hash", [d["id"] for d in c.listar(home)] == [disp["id"]] and all("hash" not in d for d in c.listar(home)))

p = disp["permisos"]
debe("permisos por defecto del plan", p == {"ver": True, "escribir": True, "controlar": True, "pr": True, "lanzar": True, "integrar": False})
debe("permite: ver sí, integrar no", c.permite(disp, "ver") and not c.permite(disp, "integrar"))
debe("no existen permisos de shell ni de archivos", not c.permite(disp, "shell") and not c.permite(disp, "archivos") and not c.permite(None, "ver"))
d2 = c.permisos(home, disp["id"], {"integrar": True, "escribir": False, "shell": True, "ver": "si"})
debe("permisos: cambia los conocidos y booleanos", d2["permisos"]["integrar"] is True and d2["permisos"]["escribir"] is False)
debe("permisos: ignora los desconocidos y los no booleanos", "shell" not in d2["permisos"] and d2["permisos"]["ver"] is True)
debe("permisos de un id que no existe: None", c.permisos(home, "noexiste", {"ver": False}) is None)
debe("el cambio se ve al autenticar", c.permite(c.autenticar(home, cred), "integrar"))

debe("revocar devuelve True", c.revocar(home, disp["id"]) is True)
debe("revocar es inmediato", c.autenticar(home, cred) is None and c.listar(home) == [])
debe("revocar lo que no existe: False", c.revocar(home, disp["id"]) is False)
debe("sin dispositivos ni código, la puerta se apaga", c.activa(home) is False)

# Caducidad
cod = c.nuevo_codigo(home, ahora=1000)
debe("a los 299 s sigue vigente", c.activa(home, ahora=1299) is True)
debe("a los 301 s ya no", c.activa(home, ahora=1301) is False)
debe("canjear caducado", clave(c.canjear, home, cod, "x", ahora=1301) == "codigo_caducado")

# Intentos
cod = c.nuevo_codigo(home)
r = [clave(c.canjear, home, f"malo-{i:018d}") for i in range(5)]
debe("cinco fallos: todos inválidos", r == ["codigo_invalido"] * 5)
debe("tras cinco fallos, ni el bueno entra", clave(c.canjear, home, cod) == "codigo_caducado")
debe("y la puerta se apaga", c.activa(home) is False)

# Un código nuevo anula el anterior
viejo = c.nuevo_codigo(home)
nuevo = c.nuevo_codigo(home)
debe("un código nuevo anula el anterior", viejo != nuevo and clave(c.canjear, home, viejo) == "codigo_invalido")
cred, disp = c.canjear(home, nuevo, "")
debe("sin nombre, pone uno genérico", disp["nombre"].strip() != "")
cod = c.nuevo_codigo(home)
_, raro = c.canjear(home, cod, "a\x00b\n<script>" + "z" * 200)
debe("nombre sin caracteres de control y de 40 como mucho", len(raro["nombre"]) <= 40 and "\n" not in raro["nombre"] and "\x00" not in raro["nombre"])

# Tope de dispositivos
for i in range(c.MAX_DISPOSITIVOS - 2):
    c.canjear(home, c.nuevo_codigo(home), f"d{i}")
debe("diez dispositivos", len(c.listar(home)) == 10)
debe("el undécimo no entra", clave(c.canjear, home, c.nuevo_codigo(home), "once") == "demasiados_dispositivos")
debe("ids únicos", len({d["id"] for d in c.listar(home)}) == 10)

# Último uso y registro
antes = c.autenticar(home, cred, ahora=5000)["ultimo_uso"]
despues = c.autenticar(home, cred, ahora=9000)["ultimo_uso"]
debe("autenticar anota el último uso", antes == 5000 and despues == 9000)
c.registrar(home, disp, "texto", "sys_demo")
c.registrar(home, disp, "emparejar")
log = open(os.path.join(home, "celular.log"), encoding="utf-8").read().splitlines()
debe("registro: una línea por acción", len(log) == 2 and disp["id"] in log[0] and "texto" in log[0] and "sys_demo" in log[0])
debe("registro con 0600", stat.S_IMODE(os.stat(os.path.join(home, "celular.log")).st_mode) == 0o600)
debe("la credencial no aparece en el registro", cred not in "\n".join(log))

# Archivo roto: no revienta y no deja entrar
open(ruta, "w").write("{roto")
debe("archivo roto: nadie entra y no falla", c.autenticar(home, cred) is None and c.listar(home) == [] and c.activa(home) is False)
sys.exit(1 if f else 0)
PY

echo "2. Puerta móvil: rutas, credencial y permisos (puerta)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, threading, urllib.error, urllib.request
from http.server import ThreadingHTTPServer
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import celular, puerta
except Exception as e:
    debe(f"existen los módulos celular y puerta ({e})", False)
    sys.exit(1)
home = os.path.join(os.environ["T"], "http")
os.makedirs(home)
AGENTES = [
    {"agente": "sys_demo", "apodo": "Demo", "proyecto": "sys_demo", "viva": True, "estado": "te_necesita", "titulo": "Arreglar el login",
     "tarea": "", "rama": "agente/x", "worktree": "/Users/alguien/secreto/wt", "motor": "claude", "modelo": "m", "edad": 12},
    {"agente": "otro", "apodo": "", "proyecto": "otro", "viva": True, "estado": "trabajando", "titulo": "", "tarea": "", "rama": "",
     "worktree": "/Users/alguien/otro", "motor": "codex", "modelo": "", "edad": 3},
]
srv = ThreadingHTTPServer(("127.0.0.1", 0), puerta.crear_manejador(home, lambda: AGENTES, 0))
P = srv.server_address[1]
srv.RequestHandlerClass.puerto = P
threading.Thread(target=srv.serve_forever, daemon=True).start()
LOCAL = f"127.0.0.1:{P}"

def pide(ruta, metodo="GET", cuerpo=None, cab=None, host=None):
    datos = json.dumps(cuerpo).encode() if isinstance(cuerpo, (dict, list)) else cuerpo
    r = urllib.request.Request(f"http://127.0.0.1:{P}{ruta}", data=datos, method=metodo)
    r.add_header("Host", host or LOCAL)
    if datos is not None:
        r.add_header("Content-Type", "application/json")
    for k, v in (cab or {}).items():
        r.add_header(k, v)
    try:
        with urllib.request.urlopen(r, timeout=5) as resp:
            return resp.status, resp.read().decode(), resp.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers
def error(t):
    try:
        return json.loads(t[1]).get("error")
    except Exception:
        return None

debe("sin nada ligado, la puerta responde 404", pide("/m/api/v1/agentes")[0] == 404)
cod = celular.nuevo_codigo(home)
debe("no sirve la raíz ni el panel de escritorio", pide("/")[0] == 404 and pide("/es/")[0] == 404 and pide("/api/resumen")[0] == 404)
debe("no sirve acciones del panel", pide("/api/accion", "POST", {"op": "lanzar"})[0] == 404)
r = pide("/m/api/v1/agentes")
debe("sin credencial: 401 con clave", r[0] == 401 and error(r) == "sin_credencial")
debe("respuestas JSON sin caché y sin marcos", "application/json" in r[2].get("Content-Type", "") and r[2].get("Cache-Control") == "no-store"
     and r[2].get("X-Frame-Options") == "DENY" and r[2].get("X-Content-Type-Options") == "nosniff")
r = pide("/m/api/v1/agentes", host="malo.example.com")
debe("Host ajeno: 403", r[0] == 403 and error(r) == "host")
debe("ruta desconocida bajo /m/: 404 con clave", error(pide("/m/api/v1/nada")) == "no_encontrado")

# Emparejar
r = pide("/m/api/v1/emparejar", "POST", b"{no json")
debe("cuerpo roto: 400", r[0] == 400 and error(r) == "peticion")
r = pide("/m/api/v1/emparejar", "POST", b"x" * 5000)
debe("cuerpo demasiado grande: 413", r[0] == 413)
r = pide("/m/api/v1/emparejar", "POST", {"codigo": cod, "nombre": "x"}, {"Origin": "https://malo.example.com"})
debe("Origin ajeno al emparejar: 403", r[0] == 403 and error(r) == "origen")
r = pide("/m/api/v1/emparejar", "POST", {"codigo": "equivocado-0000000000000"})
debe("código equivocado: 403 con clave", r[0] == 403 and error(r) == "codigo_invalido")
r = pide("/m/api/v1/emparejar", "POST", {"codigo": cod, "nombre": "Pixel"}, {"Origin": f"http://{LOCAL}"})
cuerpo = json.loads(r[1]) if r[0] == 200 else {}
galleta = r[2].get("Set-Cookie", "")
debe("emparejar: 200 con el dispositivo", r[0] == 200 and cuerpo.get("dispositivo", {}).get("nombre") == "Pixel")
debe("la credencial no va en el cuerpo si no se pide", "credencial" not in cuerpo)
debe("cookie HttpOnly, Secure, SameSite=Strict y solo para /m/", galleta.startswith("dixi_movil=") and all(x in galleta for x in ("HttpOnly", "Secure", "SameSite=Strict", "Path=/m/")))
cred = galleta.split(";")[0].split("=", 1)[1] if galleta else ""
debe("el código ya no sirve", error(pide("/m/api/v1/emparejar", "POST", {"codigo": cod})) == "codigo_caducado")

# Con cookie
C = {"Cookie": f"otra=1; dixi_movil={cred}"}
r = pide("/m/api/v1/agentes", cab=C)
lista = json.loads(r[1]) if r[0] == 200 else {}
debe("agentes con cookie: 200", r[0] == 200 and [a["agente"] for a in lista.get("agentes", [])] == ["sys_demo", "otro"])
debe("marca los que te necesitan", lista.get("te_necesita") == 1 and lista["agentes"][0]["te_necesita"] is True and lista["agentes"][1]["te_necesita"] is False)
debe("lleva apodo, proyecto, estado, título y edad", all(k in lista["agentes"][0] for k in ("apodo", "proyecto", "estado", "titulo", "edad", "viva", "rama")))
debe("no viajan rutas del disco", "worktree" not in lista["agentes"][0] and "/Users/alguien" not in r[1])
r = pide("/m/api/v1/sesion", cab=C)
ses = json.loads(r[1]) if r[0] == 200 else {}
debe("sesion: dispositivo y permisos", ses.get("dispositivo", {}).get("nombre") == "Pixel" and ses["dispositivo"]["permisos"]["integrar"] is False)
debe("sesion: versión de la API", ses.get("api") == 1)

# Portador (apps nativas, curl)
cod2 = celular.nuevo_codigo(home)
r = pide("/m/api/v1/emparejar", "POST", {"codigo": cod2, "nombre": "curl", "portador": True})
c2 = json.loads(r[1]) if r[0] == 200 else {}
debe("portador: la credencial va en el cuerpo y no hay cookie", bool(c2.get("credencial")) and not r[2].get("Set-Cookie"))
B = {"Authorization": "Bearer " + c2.get("credencial", "x")}
debe("agentes con Authorization: Bearer", pide("/m/api/v1/agentes", cab=B)[0] == 200)
debe("Bearer equivocado: 401", pide("/m/api/v1/agentes", cab={"Authorization": "Bearer nada"})[0] == 401)

# Permisos en el servidor
celular.permisos(home, c2["dispositivo"]["id"], {"ver": False})
r = pide("/m/api/v1/agentes", cab=B)
debe("sin permiso de ver: 403 con clave", r[0] == 403 and error(r) == "sin_permiso")
debe("sesion sigue respondiendo", pide("/m/api/v1/sesion", cab=B)[0] == 200)

# Revocar
celular.revocar(home, c2["dispositivo"]["id"])
debe("revocado: 401 al instante", pide("/m/api/v1/agentes", cab=B)[0] == 401)

# Host configurado (red privada) y Origin propio
os.environ["DIXI_TOWER_MOBILE_HOSTS"] = "mi-mac.cola-pez.ts.net, otro.ts.net:8443, malo host, http://x"
debe("hosts: locales y configurados válidos", puerta.hosts(home, P) >= {f"localhost:{P}", LOCAL, "mi-mac.cola-pez.ts.net", "otro.ts.net:8443"}
     and "malo host" not in puerta.hosts(home, P) and "http://x" not in puerta.hosts(home, P))
debe("Host de la red privada: entra", pide("/m/api/v1/agentes", cab=C, host="mi-mac.cola-pez.ts.net")[0] == 200)
cod3 = celular.nuevo_codigo(home)
r = pide("/m/api/v1/emparejar", "POST", {"codigo": cod3, "nombre": "ts"}, {"Origin": "https://mi-mac.cola-pez.ts.net"}, host="mi-mac.cola-pez.ts.net")
debe("emparejar con Origin https del host propio", r[0] == 200)
del os.environ["DIXI_TOWER_MOBILE_HOSTS"]
with open(os.path.join(home, "config.json"), "w") as fh:
    json.dump({"celular_hosts": ["casa.ts.net", 7, "con espacio"]}, fh)
debe("hosts desde la configuración", "casa.ts.net" in puerta.hosts(home, P) and "con espacio" not in puerta.hosts(home, P) and "mi-mac.cola-pez.ts.net" not in puerta.hosts(home, P))

log = open(os.path.join(home, "celular.log"), encoding="utf-8").read()
debe("emparejar queda en el registro, sin credenciales", "emparejar" in log and cred not in log and cod not in log)
metodos = [pide("/m/api/v1/agentes", m, cab=C)[0] for m in ("PUT", "DELETE", "PATCH")]
debe("PUT, DELETE y PATCH no existen", all(m in (404, 405, 501) for m in metodos))
srv.shutdown()
sys.exit(1 if f else 0)
PY

echo "3. La puerta se enciende y se apaga sola"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, socket, sys, urllib.error, urllib.request
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import celular, puerta
except Exception as e:
    debe(f"existen los módulos celular y puerta ({e})", False)
    sys.exit(1)
home = os.path.join(os.environ["T"], "vida")
os.makedirs(home)
s = socket.socket(); s.bind(("127.0.0.1", 0)); libre = s.getsockname()[1]; s.close()
def abierto():
    try:
        socket.create_connection(("127.0.0.1", libre), timeout=1).close()
        return True
    except OSError:
        return False
debe("puerto por defecto 4311", puerta.PUERTO == 4311)
p = puerta.Puerta(home, lambda: [], libre)
p.sincronizar()
debe("sin nada ligado, no escucha", not p.viva() and not abierto())
cod = celular.nuevo_codigo(home)
p.sincronizar()
debe("con un código vigente, escucha", p.viva() and abierto())
debe("escucha solo en 127.0.0.1", p.direccion()[0] == "127.0.0.1")
p.sincronizar()
debe("sincronizar dos veces no la duplica", p.viva() and abierto())
r = urllib.request.Request(f"http://127.0.0.1:{libre}/m/api/v1/emparejar", data=json.dumps({"codigo": cod, "portador": True}).encode(), method="POST")
cred = json.loads(urllib.request.urlopen(r, timeout=5).read())["credencial"]
p.sincronizar()
debe("con un dispositivo ligado, sigue encendida", p.viva())
for d in celular.listar(home):
    celular.revocar(home, d["id"])
p.sincronizar()
debe("al quitar el último, se apaga", not p.viva() and not abierto())
# Puerto ocupado: no revienta
ocupa = socket.socket(); ocupa.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); ocupa.bind(("127.0.0.1", libre)); ocupa.listen(1)
celular.nuevo_codigo(home)
try:
    p.sincronizar()
    debe("puerto ocupado: no falla y no queda viva", not p.viva())
except Exception as e:
    debe(f"puerto ocupado: no falla ({e})", False)
ocupa.close()
p.sincronizar()
debe("al liberarse el puerto, enciende", p.viva())
p.apagar()
debe("apagar la cierra", not p.viva() and not abierto())
sys.exit(1 if f else 0)
PY

echo "4. El panel de escritorio y la puerta están separados"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, secrets, sys, threading, urllib.error, urllib.request
from http.server import ThreadingHTTPServer
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import panel, celular, puerta
except Exception as e:
    debe(f"existen panel, celular y puerta ({e})", False)
    sys.exit(1)
home = panel.HOME_AG
srv = ThreadingHTTPServer(("127.0.0.1", 0), panel.Manejador)
panel.PUERTO = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
movil = ThreadingHTTPServer(("127.0.0.1", 0), puerta.crear_manejador(home, panel.ligero, 0))
PM = movil.server_address[1]
movil.RequestHandlerClass.puerto = PM
threading.Thread(target=movil.serve_forever, daemon=True).start()
def pide(puerto, ruta, metodo="GET", cuerpo=None, cab=None):
    datos = json.dumps(cuerpo).encode() if cuerpo is not None else None
    r = urllib.request.Request(f"http://127.0.0.1:{puerto}{ruta}", data=datos, method=metodo)
    for k, v in (cab or {}).items():
        r.add_header(k, v)
    try:
        with urllib.request.urlopen(r, timeout=5) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
cred, disp = celular.canjear(home, celular.nuevo_codigo(home), "cruce")
B = {"Authorization": f"Bearer {cred}"}
debe("la credencial del celular entra por la puerta", pide(PM, "/m/api/v1/agentes", cab=B)[0] == 200)
debe("la lista sale de panel.ligero", json.loads(pide(PM, "/m/api/v1/agentes", cab=B)[1]).get("agentes") == [])
r = pide(panel.PUERTO, "/api/accion", "POST", {"op": "nada"}, {"Authorization": f"Bearer {cred}", "Cookie": f"dixi_movil={cred}", "Content-Type": "application/json"})
debe("la credencial del celular no abre las acciones del panel de escritorio", r[0] == 403)
debe("el panel de escritorio no sirve rutas /m/", pide(panel.PUERTO, "/m/api/v1/agentes", cab=B)[0] in (403, 404))
otra = secrets.token_urlsafe(32)
r = pide(PM, "/m/api/v1/agentes", cab={"Authorization": f"Bearer {otra}", "Cookie": f"dixi_movil={otra}"})
debe("la puerta rechaza un secreto que no es de un dispositivo", r[0] == 401)
fuente = open(os.path.join(os.environ["SRC"], "panel.py"), encoding="utf-8").read()
debe("el panel arranca el bucle de la puerta", "puerta.Puerta(" in fuente and ".bucle" in fuente)
debe("se puede desactivar con DIXI_TOWER_MOBILE=0", "DIXI_TOWER_MOBILE" in fuente)
fp = open(os.path.join(os.environ["SRC"], "puerta.py"), encoding="utf-8").read()
debe("la puerta nunca escucha en 0.0.0.0", "0.0.0.0" not in fp and '"127.0.0.1"' in fp)
debe("la puerta no importa el panel: solo conoce credenciales de dispositivo", "import panel" not in fp and "from panel" not in fp)
srv.shutdown(); movil.shutdown()
sys.exit(1 if f else 0)
PY

echo "5. Comando dixi-tower celular"
debe() { if [ "$2" = 1 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
CLI="$T/datos-cli"; mkdir -p "$CLI"
correr() { DIXI_TOWER_HOME="$CLI" DIXI_AGENTES_HOME="$CLI" bash "$SRC/agentes.sh" "$@" 2>&1; }
salida="$(correr celular lista)"; rc=$?
debe "lista sin dispositivos: sale con 0 y lo dice" "$([ $rc = 0 ] && echo "$salida" | grep -qi 'no phone' && echo 1 || echo 0)"
salida="$(correr celular ligar)"; rc=$?
codigo="$(echo "$salida" | grep -Eo '[A-Za-z0-9_-]{22,}' | head -1)"
debe "ligar imprime un código" "$([ $rc = 0 ] && [ -n "$codigo" ] && echo 1 || echo 0)"
debe "ligar dice cuánto vale y en qué puerto" "$(echo "$salida" | grep -q '5 min' && echo "$salida" | grep -q '4311' && echo 1 || echo 0)"
debe "en español con DIXI_TOWER_LANG=es" "$(DIXI_TOWER_LANG=es correr celular lista | grep -qi 'ningún celular' && echo 1 || echo 0)"
id="$(SRC="$SRC" CLI="$CLI" COD="$codigo" python3 -B -c '
import os, sys
sys.path.insert(0, os.environ["SRC"])
import celular
print(celular.canjear(os.environ["CLI"], os.environ["COD"], "Mi teléfono")[1]["id"])' 2>/dev/null)"
debe "el código del comando se puede canjear" "$([ -n "$id" ] && echo 1 || echo 0)"
salida="$(correr phone list)"
debe "phone list muestra el dispositivo" "$([ -n "$id" ] && echo "$salida" | grep -q "$id" && echo "$salida" | grep -q 'Mi teléfono' && echo 1 || echo 0)"
debe "la lista no muestra hashes" "$(echo "$salida" | grep -Eq '[0-9a-f]{64}' && echo 0 || echo 1)"
correr celular quitar noexiste >/dev/null; rc=$?
debe "quitar uno que no existe: sale con 1" "$([ $rc = 1 ] && echo 1 || echo 0)"
correr phone remove "${id:-x}" >/dev/null; rc=$?
debe "phone remove lo quita" "$([ $rc = 0 ] && correr celular lista | grep -qi 'no phone' && echo 1 || echo 0)"
correr celular >/dev/null; rc=$?
debe "sin subcomando: uso y sale con 2" "$([ $rc = 2 ] && echo 1 || echo 0)"
debe "la ayuda menciona el comando (es y en)" "$([ "$(grep -c 'dixi-tower celular\|dixi-tower phone' "$SRC/agentes.sh")" -ge 2 ] && echo 1 || echo 0)"

echo "6. Catálogos y CI"
debe "mensajes del comando en es y en" "$(grep -q '"celular_sin_dispositivos"' "$SRC/mensajes.py" && echo 1 || echo 0)"
for i in pt fr de; do
  debe "mensajes del comando en $i" "$(grep -q '"celular_sin_dispositivos"' "$SRC/locales/mensajes.$i.json" && echo 1 || echo 0)"
done
debe "la CI corre estas pruebas" "$(grep -q 'tests/celular.sh' "$AQUI/.github/workflows/ci.yml" && echo 1 || echo 0)"
debe "el CHANGELOG lo anota" "$(sed -n '/## \[Sin publicar\]/,/^## \[[0-9]/p' "$AQUI/CHANGELOG.md" | grep -qi 'celular' && echo 1 || echo 0)"

echo
if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "Fallaron $fallos bloques o comprobaciones."; exit 1; fi
