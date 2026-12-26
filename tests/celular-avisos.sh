#!/usr/bin/env bash
# Celular, entrega 1d: la página se instala como app y la torre avisa cuando un agente te necesita.
#
# Contrato que fijan estas pruebas (sobre el de tests/celular.sh, celular-api.sh y celular-pagina.sh):
#   avisos   src/dixi_tower/avisos.py, sin dependencias nuevas: firma con el `openssl` del sistema.
#            disponible() -> hay openssl
#            clave_publica(home) -> la clave VAPID pública de esta torre (65 bytes, base64url); la privada
#              queda en <home>/avisos-vapid.pem con modo 0600 y no sale de ahí
#            ficha(home, endpoint, ahora=None) -> JWT ES256 con aud = origen del endpoint, exp < 24 h y sub https
#            endpoint_valido(url) -> solo https de los servicios de avisos conocidos (Apple, Google, Mozilla, Windows)
#            enviar(home, endpoint, abrir=None) -> código HTTP del servicio; POST sin cuerpo (el aviso va vacío)
#            Vigia(home, agentes, enviar): paso() manda un aviso a cada celular suscrito cuando un agente
#              pasa a «te necesita»; el primer paso solo toma nota; 404/410 quitan la suscripción
#   celular  guardar_aviso(home, id, endpoint|"") y avisos(home) -> [(id, endpoint)]; la vista del
#            dispositivo lleva "avisos": bool y nunca el endpoint
#   puerta   GET /m/<idioma>/manifest.webmanifest, /m/sw.js, /m/icono-{180,192,512}.png (sin credencial)
#            GET  /m/api/v1/avisos          -> {disponible, clave, suscrito}
#            POST /m/api/v1/avisos/suscribir {endpoint} · avisos/quitar · avisos/probar
#   página   enlaza el manifest y el ícono; permite registrar el service worker (worker-src 'self');
#            botón de avisos; el service worker no guarda nada de la API
#   CLI      dixi-tower celular avisos   (phone notifications)
#
#   tests/celular-avisos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$AQUI/src/dixi_tower"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-celavi.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export AQUI SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-celavi-$$" LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID DIXI_TOWER_MOBILE_HOSTS DIXI_TOWER_MOBILE_PORT DIXI_TOWER_MOBILE
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0
debe() { if [ "$2" = 1 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }

echo "1. Clave y firma VAPID (se verifica con openssl, aparte)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import base64, json, os, stat, subprocess, sys, time
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import avisos
except Exception as e:
    debe(f"existe avisos.py ({e})", False); sys.exit(1)
def b64(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
home = os.path.join(os.environ["T"], "vapid"); os.makedirs(home)
debe("hay openssl en este equipo", avisos.disponible())
clave = avisos.clave_publica(home)
cruda = b64(clave)
debe("clave pública: 65 bytes sin comprimir, en base64url sin relleno", len(cruda) == 65 and cruda[0] == 4 and "=" not in clave and "+" not in clave and "/" not in clave)
pem = os.path.join(home, "avisos-vapid.pem")
debe("la privada queda en avisos-vapid.pem con modo 0600", os.path.isfile(pem) and stat.S_IMODE(os.stat(pem).st_mode) == 0o600)
debe("la clave es estable entre llamadas", avisos.clave_publica(home) == clave)
ahora = 1_800_000_000
ficha = avisos.ficha(home, "https://web.push.apple.com/QABC-def_123", ahora=ahora)
partes = ficha.split(".")
debe("la ficha es un JWT de tres partes", len(partes) == 3)
cab, cuerpo, firma = json.loads(b64(partes[0])), json.loads(b64(partes[1])), b64(partes[2])
debe("cabecera ES256", cab == {"typ": "JWT", "alg": "ES256"})
debe("aud es el origen del servicio, sin ruta", cuerpo.get("aud") == "https://web.push.apple.com")
debe("caduca en menos de 24 h", ahora < cuerpo.get("exp", 0) <= ahora + 86400)
debe("sub es una URL https, no un correo de la persona", str(cuerpo.get("sub", "")).startswith("https://") and "@" not in cuerpo["sub"])
debe("la ficha no lleva nada más", set(cuerpo) == {"aud", "exp", "sub"})
debe("firma cruda r||s de 64 bytes", len(firma) == 64)
def der_entero(b):
    b = b.lstrip(b"\0") or b"\0"
    if b[0] & 0x80:
        b = b"\0" + b
    return b"\x02" + bytes([len(b)]) + b
der = der_entero(firma[:32]) + der_entero(firma[32:])
der = b"\x30" + bytes([len(der)]) + der
pub, sig, msg = (os.path.join(home, n) for n in ("pub.pem", "firma.der", "mensaje"))
subprocess.run(["openssl", "ec", "-in", pem, "-pubout", "-out", pub], capture_output=True)
open(sig, "wb").write(der); open(msg, "w").write(partes[0] + "." + partes[1])
r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub, "-signature", sig, msg], capture_output=True, text=True)
debe("openssl verifica la firma con la clave pública", r.returncode == 0 and "OK" in r.stdout)
esp = subprocess.run(["openssl", "ec", "-in", pem, "-pubout", "-outform", "DER"], capture_output=True).stdout
debe("la clave pública anunciada es la de la privada", esp[-65:] == cruda)
otra = avisos.ficha(home, "https://fcm.googleapis.com/fcm/send/abc", ahora=ahora)
debe("cada servicio recibe su propio aud", json.loads(b64(otra.split(".")[1]))["aud"] == "https://fcm.googleapis.com")

real = avisos.shutil.which
avisos.shutil.which = lambda *_: None
vacio = os.path.join(os.environ["T"], "sin-openssl"); os.makedirs(vacio)
try:
    debe("sin openssl: no disponible", avisos.disponible() is False)
    try:
        avisos.clave_publica(vacio); bien = False
    except avisos.Error as e:
        bien = e.clave == "sin_openssl"
    debe("sin openssl: clave_publica falla con sin_openssl y no crea nada", bien and not os.listdir(vacio))
finally:
    avisos.shutil.which = real
sys.exit(1 if f else 0)
PY

echo "2. A qué servicios puede hablar la torre"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import avisos
buenos = ["https://web.push.apple.com/QGk3_abc-DEF", "https://fcm.googleapis.com/fcm/send/abc:DEF_1-2",
          "https://updates.push.services.mozilla.com/wpush/v2/gAAAA", "https://wns2-par02p.notify.windows.com/w/?token=AwYAAA%2f"]
for u in buenos:
    debe("vale: " + u.split("/")[2], avisos.endpoint_valido(u))
malos = {"http sin TLS": "http://web.push.apple.com/abc", "localhost": "https://localhost/abc", "IP": "https://169.254.169.254/latest",
         "sufijo falso": "https://fcm.googleapis.com.evil.example/abc", "prefijo falso": "https://evilweb.push.apple.com/abc",
         "con usuario": "https://a@web.push.apple.com/abc", "otro puerto": "https://web.push.apple.com:8443/abc",
         "sin ruta": "https://web.push.apple.com", "con espacio": "https://web.push.apple.com/a b", "salto de línea": "https://web.push.apple.com/a\r\nX: y",
         "demasiado largo": "https://web.push.apple.com/" + "a" * 2100, "no es texto": None, "vacío": "", "otro esquema": "file:///etc/passwd"}
for n, u in malos.items():
    debe("no vale: " + n, avisos.endpoint_valido(u) is False)
sys.exit(1 if f else 0)
PY

echo "3. Suscripciones, envío y vigía (con un servicio de avisos simulado)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import avisos, celular
home = os.path.join(os.environ["T"], "sus"); os.makedirs(home)
def ligar(nombre):
    return celular.canjear(home, celular.nuevo_codigo(home), nombre)[1]["id"]
a, b = ligar("uno"), ligar("dos")
E1, E2 = "https://web.push.apple.com/uno", "https://fcm.googleapis.com/fcm/send/dos"
debe("sin suscripciones al ligar", celular.avisos(home) == [] and all(d["avisos"] is False for d in celular.listar(home)))
debe("guardar_aviso guarda el endpoint del dispositivo", celular.guardar_aviso(home, a, E1) is True and celular.avisos(home) == [(a, E1)])
celular.guardar_aviso(home, b, E2)
vista = {d["id"]: d for d in celular.listar(home)}
debe("la vista dice si tiene avisos, sin el endpoint", vista[a]["avisos"] is True and "push.apple" not in json.dumps(celular.listar(home)) and "fcm" not in json.dumps(celular.listar(home)))
debe("dispositivo desconocido: no guarda", celular.guardar_aviso(home, "nadie", E1) is False)
debe("el archivo sigue en 0600", oct(os.stat(os.path.join(home, "dispositivos.json")).st_mode & 0o777) == "0o600")
celular.guardar_aviso(home, b, "")
debe('guardar_aviso con "" la quita', celular.avisos(home) == [(a, E1)])
celular.guardar_aviso(home, b, E2)
cred = celular.canjear(home, celular.nuevo_codigo(home), "tres")
debe("autenticar no devuelve el endpoint", "aviso" not in json.dumps({k: v for k, v in celular.autenticar(home, cred[0]).items() if k != "avisos"}))

pedidos = []
class Resp:
    def __init__(self, codigo): self.status = codigo
    def __enter__(self): return self
    def __exit__(self, *_): return False
def abrir(req, timeout=None):
    pedidos.append(req)
    return Resp(201)
codigo = avisos.enviar(home, E1, abrir=abrir)
r = pedidos[0]
cab = {k.lower(): v for k, v in r.header_items()}
debe("enviar devuelve el código del servicio", codigo == 201)
debe("POST al endpoint, sin cuerpo: el aviso va vacío", r.get_method() == "POST" and r.full_url == E1 and not r.data)
debe("TTL y urgencia", cab.get("ttl", "").isdigit() and int(cab["ttl"]) > 0 and cab.get("urgency") == "high")
aut = cab.get("authorization", "")
debe("Authorization vapid con la ficha y la clave pública", aut.startswith("vapid t=") and (", k=" + avisos.clave_publica(home)) in aut and aut.count(".") == 2)
debe("no sigue redirecciones ni manda nada de la torre", "cookie" not in cab and "referer" not in cab)
def cae(req, timeout=None):
    raise OSError("sin red")
debe("sin red: devuelve 0, no revienta", avisos.enviar(home, E1, abrir=cae) == 0)
debe("endpoint no permitido: no sale ninguna petición", avisos.enviar(home, "https://evil.example/x", abrir=lambda *a, **k: 1 / 0) == 0)

estado = {"agentes": [{"agente": "p1", "viva": True, "estado": "trabajando"}], "codigos": {}}
enviados = []
def manda(h, endpoint):
    enviados.append(endpoint)
    return estado["codigos"].get(endpoint, 201)
reloj = [1000.0]
v = avisos.Vigia(home, lambda: estado["agentes"], enviar=manda, ahora=lambda: reloj[0])
estado["agentes"] = [{"agente": "p1", "viva": True, "estado": "te_necesita"}]
v.paso()
debe("el primer paso solo toma nota (al arrancar la torre no avisa de lo viejo)", enviados == [])
estado["agentes"].append({"agente": "p2", "viva": True, "estado": "te_necesita"})
reloj[0] += 60; v.paso()
debe("un agente nuevo que te necesita: un aviso por celular suscrito", sorted(enviados) == sorted([E1, E2]))
reloj[0] += 60; v.paso()
debe("mismo estado: no repite", len(enviados) == 2)
estado["agentes"][0]["estado"] = "trabajando"; reloj[0] += 60; v.paso()
estado["agentes"][0]["estado"] = "te_necesita"; reloj[0] += 60; v.paso()
debe("vuelve a necesitarte: avisa otra vez", len(enviados) == 4)
estado["agentes"].append({"agente": "p3", "viva": False, "estado": "te_necesita"}); reloj[0] += 60; v.paso()
debe("un agente cerrado no avisa", len(enviados) == 4)
estado["agentes"].append({"agente": "p4", "viva": True, "estado": "te_necesita"}); reloj[0] += 5; v.paso()
debe("no más de un aviso cada 30 s: el siguiente espera", len(enviados) == 4)
reloj[0] += 40; v.paso()
debe("pasado el plazo, sale el aviso pendiente", len(enviados) == 6)
estado["codigos"][E2] = 410
estado["agentes"].append({"agente": "p5", "viva": True, "estado": "te_necesita"}); reloj[0] += 60; v.paso()
debe("410 del servicio: la suscripción caducada se quita", celular.avisos(home) == [(a, E1)])
celular.guardar_aviso(home, a, "")
estado["agentes"].append({"agente": "p6", "viva": True, "estado": "te_necesita"}); reloj[0] += 60
antes = len(enviados); v.paso()
debe("sin suscripciones: no envía", len(enviados) == antes)
def roto():
    raise RuntimeError("panel caído")
debe("si falla la lista de agentes, el paso no revienta", avisos.Vigia(home, roto, enviar=manda).paso() is None)
sys.exit(1 if f else 0)
PY

echo "4. Puerta: app instalable y API de avisos"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, re, struct, sys, threading, urllib.error, urllib.request
from http.server import ThreadingHTTPServer
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import avisos, celular, movil, puerta
IDIOMAS = ("es", "en", "pt", "fr", "de")
home = os.path.join(os.environ["T"], "puerta"); os.makedirs(home)
probados = []
servicios = {"aviso": lambda h, e: (probados.append(e), 201)[1]}
clase = puerta.crear_manejador(home, lambda: [], 0, servicios)
srv = ThreadingHTTPServer(("127.0.0.1", 0), clase)
P = srv.server_address[1]; clase.puerto = P
threading.Thread(target=srv.serve_forever, daemon=True).start()
def pide(ruta, metodo="GET", cuerpo=None, cab=None, binario=False):
    datos = json.dumps(cuerpo).encode() if isinstance(cuerpo, (dict, list)) else cuerpo
    r = urllib.request.Request(f"http://127.0.0.1:{P}{ruta}", data=datos, method=metodo)
    for k, v in (cab or {}).items():
        r.add_header(k, v)
    try:
        with urllib.request.urlopen(r, timeout=10) as resp:
            c = resp.read()
            return resp.status, (c if binario else c.decode()), resp.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers
debe("puerta apagada: manifest, service worker e ícono responden 404",
     [pide(u)[0] for u in ("/m/es/manifest.webmanifest", "/m/sw.js", "/m/icono-192.png")] == [404, 404, 404])
credencial, disp = celular.canjear(home, celular.nuevo_codigo(home), "iPhone")
B = {"Authorization": "Bearer " + credencial}

nombres = set()
for i in IDIOMAS:
    r = pide(f"/m/{i}/manifest.webmanifest")
    try:
        m = json.loads(r[1])
    except ValueError:
        m = {}
    nombres.add(m.get("name"))
    iconos = {x.get("sizes"): x for x in m.get("icons", [])}
    bien = (r[0] == 200 and "manifest+json" in (r[2].get("Content-Type") or "") and m.get("lang") == i
            and m.get("start_url") == f"/m/{i}/" and m.get("scope") == "/m/" and m.get("display") == "standalone"
            and m.get("name") and m.get("short_name") and len(m["short_name"]) <= 12
            and re.match(r"^#[0-9a-f]{6}$", m.get("background_color", "")) and re.match(r"^#[0-9a-f]{6}$", m.get("theme_color", ""))
            and {"192x192", "512x512"} <= set(iconos) and all(x.get("type") == "image/png" and x.get("src", "").startswith("/m/icono-") for x in iconos.values())
            and any("maskable" in (x.get("purpose") or "") for x in m["icons"]))
    debe(f"/m/{i}/manifest.webmanifest válido e instalable", bool(bien))
debe("manifest sin datos de la torre ni de agentes", "iPhone" not in pide("/m/es/manifest.webmanifest")[1])
for lado in (180, 192, 512):
    r = pide(f"/m/icono-{lado}.png", binario=True)
    c = r[1] if r[0] == 200 else b""
    debe(f"ícono de {lado} px: PNG de ese tamaño", c[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", c[16:24]) == (lado, lado) and "image/png" in (r[2].get("Content-Type") or ""))
debe("ícono de otro tamaño: 404", pide("/m/icono-64.png")[0] == 404)
r = pide("/m/sw.js")
sw = r[1]
debe("/m/sw.js es JavaScript y su alcance es /m/", r[0] == 200 and "javascript" in (r[2].get("Content-Type") or "") and (r[2].get("Service-Worker-Allowed") in (None, "/m/")))
debe("el service worker no se queda en caché del navegador", "no-store" in (r[2].get("Cache-Control") or "") or "no-cache" in (r[2].get("Cache-Control") or ""))
debe("el service worker nunca guarda ni responde la API", "/m/api/" in sw and re.search(r"indexOf\('/m/api/'\)\s*(===|>=|!==|>)\s*-?\d", sw) is not None)
debe("atiende el aviso y el toque", "addEventListener('push'" in sw and "showNotification(" in sw and "addEventListener('notificationclick'" in sw and "openWindow(" in sw)
debe("el aviso no trae contenido: el texto lo pone el service worker", "event.data" not in sw and ".data.json(" not in sw and ".data.text(" not in sw)
debe("sin eval ni importaciones de fuera", "eval(" not in sw and "importScripts(" not in sw and "http://" not in sw and "https://" not in sw)
for i in IDIOMAS:
    h = pide(f"/m/{i}/")
    bien = (f'<link rel="manifest" href="/m/{i}/manifest.webmanifest">' in h[1] and 'rel="apple-touch-icon" href="/m/icono-180.png"' in h[1]
            and 'name="theme-color"' in h[1] and 'id="avisos"' in h[1] and "worker-src 'self'" in (h[2].get("Content-Security-Policy") or "")
            and "'unsafe-inline'" not in h[2].get("Content-Security-Policy", ""))
    debe(f"/m/{i}/ enlaza el manifest, el ícono y el botón de avisos, y deja registrar el service worker", bien)
cats = {i: json.load(open(os.path.join(os.environ["SRC"], "locales", f"movil.{i}.json"), encoding="utf-8")) for i in IDIOMAS}
NUEVAS = ("app_nombre", "app_corto", "avisos_activar", "avisos_quitar", "avisos_activos", "avisos_denegados", "avisos_no_disponibles",
          "avisos_instalar", "avisos_probar", "aviso_titulo", "aviso_cuerpo", "e_aviso_invalido", "e_avisos_sin_openssl")
debe("claves nuevas en los 5 catálogos, con las mismas claves entre idiomas",
     all(all(cats[i].get(k) for k in NUEVAS) for i in IDIOMAS) and all(set(cats[i]) == set(cats["es"]) for i in IDIOMAS))
debe("textos del aviso traducidos, no copiados del español", all(cats[i]["aviso_cuerpo"] != cats["es"]["aviso_cuerpo"] for i in IDIOMAS if i != "es"))
debe("el aviso no nombra agentes ni lleva huecos", all("{" not in cats[i]["aviso_cuerpo"] and "{" not in cats[i]["aviso_titulo"] for i in IDIOMAS))
js = pide("/m/app.js")[1]
debe("la página registra el service worker y se suscribe con la clave de la torre",
     "serviceWorker.register('/m/sw.js'" in js and "pushManager.subscribe(" in js and "userVisibleOnly:true" in js.replace(" ", "") and "applicationServerKey" in js)
debe("la página sigue sin innerHTML ni eval", "innerHTML" not in js and "eval(" not in js and "document.write" not in js)
debe("con la app abierta, avisa al llegar un agente nuevo que te necesita", "navigator.vibrate" in js)

debe("avisos sin credencial: 401", pide("/m/api/v1/avisos")[0] == 401)
r = pide("/m/api/v1/avisos", cab=B); d = json.loads(r[1])
debe("GET avisos: disponible, la clave pública y sin suscribir", r[0] == 200 and d == {"disponible": True, "clave": avisos.clave_publica(home), "suscrito": False})
E = "https://web.push.apple.com/QGk3_abc"
debe("suscribir sin credencial: 401", pide("/m/api/v1/avisos/suscribir", "POST", {"endpoint": E})[0] == 401)
r = pide("/m/api/v1/avisos/suscribir", "POST", {"endpoint": "https://evil.example/x"}, B)
debe("endpoint que no es de un servicio de avisos: 400 aviso_invalido", r[0] == 400 and json.loads(r[1]).get("error") == "aviso_invalido" and celular.avisos(home) == [])
debe("probar sin suscripción: 409", pide("/m/api/v1/avisos/probar", "POST", {}, B)[0] == 409 and probados == [])
r = pide("/m/api/v1/avisos/suscribir", "POST", {"endpoint": E, "keys": {"p256dh": "x", "auth": "y"}}, B)
debe("suscribir: guarda solo el endpoint de este dispositivo", r[0] == 200 and celular.avisos(home) == [(disp["id"], E)]
     and "p256dh" not in open(os.path.join(home, "dispositivos.json")).read())
debe("GET avisos: ahora suscrito", json.loads(pide("/m/api/v1/avisos", cab=B)[1]).get("suscrito") is True)
debe("la sesión dice que tiene avisos, sin el endpoint", '"avisos": true' in pide("/m/api/v1/sesion", cab=B)[1] and "push.apple" not in pide("/m/api/v1/sesion", cab=B)[1])
r = pide("/m/api/v1/avisos/probar", "POST", {}, B)
debe("probar: manda un aviso a este celular", r[0] == 200 and probados == [E])
galleta = {"Cookie": "dixi_movil=" + credencial}
debe("con cookie y sin Origin: 403", pide("/m/api/v1/avisos/quitar", "POST", {}, galleta)[0] == 403 and celular.avisos(home) != [])
debe("con cookie y Origin ajeno: 403", pide("/m/api/v1/avisos/suscribir", "POST", {"endpoint": E}, dict(galleta, Origin="https://evil.example"))[0] == 403)
celular.permisos(home, disp["id"], {"ver": False})
debe("sin permiso de ver: 403", pide("/m/api/v1/avisos/suscribir", "POST", {"endpoint": E}, B)[0] == 403)
celular.permisos(home, disp["id"], {"ver": True})
r = pide("/m/api/v1/avisos/quitar", "POST", {}, dict(galleta, Origin=f"http://127.0.0.1:{P}"))
debe("quitar: borra la suscripción", r[0] == 200 and celular.avisos(home) == [])
registro = open(os.path.join(home, "celular.log")).read()
debe("el registro anota alta, prueba y baja, sin el endpoint", "avisos_suscribir" in registro and "avisos_probar" in registro and "avisos_quitar" in registro and "push.apple" not in registro)
debe("PUT en avisos: 405", pide("/m/api/v1/avisos", "PUT", {}, B)[0] == 405)
real = avisos.shutil.which
avisos.shutil.which = lambda *_: None
try:
    d = json.loads(pide("/m/api/v1/avisos", cab=B)[1])
    r = pide("/m/api/v1/avisos/suscribir", "POST", {"endpoint": E}, B)
    debe("sin openssl: no disponible y suscribir responde 503", d.get("disponible") is False and r[0] == 503 and json.loads(r[1]).get("error") == "avisos_sin_openssl")
finally:
    avisos.shutil.which = real
celular.revocar(home, disp["id"])
debe("al quitar el celular se va su suscripción", celular.avisos(home) == [])
srv.shutdown()

pv = puerta.Puerta(home, lambda: [], puerto=P)
debe("la puerta lleva un vigía de avisos en su bucle", isinstance(getattr(pv, "vigia", None), avisos.Vigia))
sys.exit(1 if f else 0)
PY

echo "5. Comando dixi-tower celular avisos"
CLI="$T/cli"; mkdir -p "$CLI"
correr() { DIXI_TOWER_HOME="$CLI" DIXI_AGENTES_HOME="$CLI" bash "$SRC/agentes.sh" "$@" 2>&1; }
salida="$(correr celular avisos)"; rc=$?
debe "celular avisos: dice que están listos y que ningún celular los tiene" "$([ $rc = 0 ] && echo "$salida" | grep -qi 'notifications' && echo "$salida" | grep -q '0' && echo 1 || echo 0)"
debe "phone notifications: mismo comando en inglés" "$(correr phone notifications >/dev/null && echo 1 || echo 0)"
debe "el comando no crea la clave privada por sí solo" "$([ ! -e "$CLI/avisos-vapid.pem" ] && echo 1 || echo 0)"
uso="$(correr celular 2>&1)"
debe "la ayuda del comando nombra avisos" "$(echo "$uso" | grep -q 'notifications' && echo 1 || echo 0)"

echo "6. Empaquetado, CI y registro de cambios"
debe "pyproject empaqueta los íconos" "$(grep -q 'static/\*.png' "$AQUI/pyproject.toml" && echo 1 || echo 0)"
debe "la CI corre esta prueba" "$(grep -q 'tests/celular-avisos.sh' "$AQUI/.github/workflows/ci.yml" && echo 1 || echo 0)"
debe "el CHANGELOG lo anuncia en Sin publicar" "$(sed -n '/## \[Sin publicar\]/,/^## \[[0-9]/p' "$AQUI/CHANGELOG.md" | grep -qi 'avisos' && echo 1 || echo 0)"
debe "ninguna dependencia nueva" "$(python3 -c "
import re,sys
t=open('$AQUI/pyproject.toml').read()
m=re.search(r'^dependencies\s*=\s*\[(.*?)\]',t,re.S|re.M)
print(1 if (m is None or not m.group(1).strip()) else 0)")"

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos: $fallos"; exit 1; fi
