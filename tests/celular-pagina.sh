#!/usr/bin/env bash
# Celular, entrega 1c: la página móvil, el código QR, Ajustes › Celular y la ayuda de red.
#
# Contrato que fijan estas pruebas (sobre el de tests/celular.sh y tests/celular-api.sh):
#   qr       src/dixi_tower/qr.py, sin dependencias: matriz(texto) -> filas de 0/1 (modo byte, nivel M,
#            versiones 1 a 10; ValueError si no cabe) y svg(texto, borde=4) -> un <svg> sin scripts
#   celular  direccion(home) -> nombre público de la puerta ("" si no hay)
#            guardar_direccion(home, valor) -> lo guarda en celular_hosts de <home>/config.json sin tocar
#            lo demás; acepta «https://equipo.red.ts.net/»; "" lo borra; lo inválido: Error("direccion_invalida")
#            enlace(home, codigo, puerto) -> https://<dirección>/m/#c=<código>, o http://localhost:<puerto>/m/#c=…
#   puerta   GET /m/ -> 302 a /m/<idioma>/ según Accept-Language; GET /m/<idioma>/ -> la página, sin credencial
#            y sin datos de agentes, con Content-Security-Policy estricta (sin código ni estilos en línea);
#            GET /m/app.js y /m/app.css. Todo sigue exigiendo un Host permitido y la puerta encendida.
#            Con cookie, vale el Origin de cualquier nombre permitido (el proxy de la red privada puede cambiar Host).
#   página   locales/movil.{es,en,pt,fr,de}.json con las mismas claves; pantallas ligar, agentes, consola y pr
#   panel    api_celular(datos, idioma): op estado | ligar | quitar | direccion; pestaña «Celular» en Ajustes
#   CLI      dixi-tower celular direccion [<nombre>] · dixi-tower celular red   (phone address · phone network)
#
#   tests/celular-pagina.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$AQUI/src/dixi_tower"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-celpag.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export AQUI SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-celpag-$$" LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID DIXI_TOWER_MOBILE_HOSTS DIXI_TOWER_MOBILE_PORT DIXI_TOWER_MOBILE
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. Código QR (se decodifica con un lector escrito aparte)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
try:
    import qr
except Exception as e:
    debe(f"existe qr.py ({e})", False); sys.exit(1)

BLOQUES = {1: (1, 10), 2: (1, 16), 3: (1, 26), 4: (2, 18), 5: (2, 24), 6: (4, 16), 7: (4, 18), 8: (4, 22), 9: (5, 22), 10: (5, 26)}
CENTROS = {1: [], 2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30], 6: [6, 34], 7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 50]}
MASCARAS = [lambda x, y: (x + y) % 2 == 0, lambda x, y: y % 2 == 0, lambda x, y: x % 3 == 0, lambda x, y: (x + y) % 3 == 0,
            lambda x, y: (x // 3 + y // 2) % 2 == 0, lambda x, y: x * y % 2 + x * y % 3 == 0,
            lambda x, y: (x * y % 2 + x * y % 3) % 2 == 0, lambda x, y: ((x + y) % 2 + x * y % 3) % 2 == 0]
EXP, LOG = [0] * 512, [0] * 256
v = 1
for i in range(255):
    EXP[i], LOG[v] = v, i
    v <<= 1
    if v & 0x100:
        v ^= 0x11D
for i in range(255, 512):
    EXP[i] = EXP[i - 255]
def sindromes(bloque, n):
    res = []
    for i in range(n):
        s = 0
        for b in bloque:
            s = (EXP[LOG[s] + i] if s else 0) ^ b
        res.append(s)
    return res
def bch(valor, bits, gen, largo):
    r = valor
    for _ in range(bits):
        r = (r << 1) ^ ((r >> (largo - 2)) * gen)      # largo: bits del generador (grado + 1)
    return (valor << bits) | r

def leer(m):
    """Lector independiente: devuelve (texto, datos de control) o lanza AssertionError."""
    n = len(m)
    assert all(len(fila) == n for fila in m), "no es cuadrada"
    ver = (n - 17) // 4
    assert n == 17 + 4 * ver and ver in BLOQUES, f"tamaño {n}"
    g = lambda x, y: 1 if m[y][x] else 0
    # Buscadores: 7x7 con anillo claro y centro 3x3 oscuro, y separador claro.
    for ox, oy in ((0, 0), (n - 7, 0), (0, n - 7)):
        for dy in range(7):
            for dx in range(7):
                oscuro = dx in (0, 6) or dy in (0, 6) or (2 <= dx <= 4 and 2 <= dy <= 4)
                assert g(ox + dx, oy + dy) == int(oscuro), "buscador"
    for i in range(8):
        assert not (g(7, i) or g(i, 7) or g(n - 8, i) or g(n - 8 + i, 7) or g(7, n - 8 + i) or g(i, n - 8)), "separador"
    for i in range(8, n - 8):
        assert g(i, 6) == g(6, i) == (i + 1) % 2, "sincronía"
    assert g(8, n - 8) == 1, "módulo oscuro"
    fun = [[False] * n for _ in range(n)]
    def marca(x0, y0, x1, y1):
        for y in range(max(y0, 0), min(y1, n - 1) + 1):
            for x in range(max(x0, 0), min(x1, n - 1) + 1):
                fun[y][x] = True
    marca(0, 0, 8, 8); marca(n - 8, 0, n - 1, 8); marca(0, n - 8, 8, n - 1)
    marca(6, 0, 6, n - 1); marca(0, 6, n - 1, 6)
    cs = CENTROS[ver]
    for cy in cs:
        for cx in cs:
            if (cx, cy) in ((6, 6), (6, cs[-1]), (cs[-1], 6)):
                continue
            marca(cx - 2, cy - 2, cx + 2, cy + 2)
            for dy in range(-2, 3):
                for dx in range(-2, 3):
                    assert g(cx + dx, cy + dy) == int(max(abs(dx), abs(dy)) != 1), "alineación"
    if ver >= 7:
        marca(n - 11, 0, n - 9, 5); marca(0, n - 11, 5, n - 9)
        bits = sum(g(n - 11 + i % 3, i // 3) << i for i in range(18))
        assert bits == sum(g(i // 3, n - 11 + i % 3) << i for i in range(18)), "copias de versión"
        assert bits == bch(ver, 12, 0x1F25, 13), "BCH de versión"
    uno = [(8, i) for i in range(6)] + [(8, 7), (8, 8), (7, 8)] + [(14 - i, 8) for i in range(9, 15)]
    dos = [(n - 1 - i, 8) for i in range(8)] + [(8, n - 15 + i) for i in range(8, 15)]
    fmt = sum(g(x, y) << i for i, (x, y) in enumerate(uno))
    assert fmt == sum(g(x, y) << i for i, (x, y) in enumerate(dos)), "copias de formato"
    fmt ^= 0x5412
    assert bch(fmt >> 10, 10, 0x537, 11) == fmt, "BCH de formato"
    nivel, mascara = fmt >> 13, (fmt >> 10) & 7
    assert nivel == 0, "nivel M"
    bits = []
    x = n - 1
    while x >= 1:
        if x == 6:
            x = 5
        for paso in range(n):
            for j in (0, 1):
                xx = x - j
                yy = n - 1 - paso if ((x + 1) & 2) == 0 else paso
                if not fun[yy][xx]:
                    bits.append(g(xx, yy) ^ int(MASCARAS[mascara](xx, yy)))
        x -= 2
    total = len(bits) // 8
    cw = [int("".join(map(str, bits[i * 8:i * 8 + 8])), 2) for i in range(total)]
    nb, ec = BLOQUES[ver]
    corto = total // nb
    largos = total % nb
    datos_de = [corto - ec + (1 if j >= nb - largos else 0) for j in range(nb)]
    bloques = [[] for _ in range(nb)]
    p = 0
    for i in range(max(datos_de)):
        for j in range(nb):
            if i < datos_de[j]:
                bloques[j].append(cw[p]); p += 1
    correccion = [[] for _ in range(nb)]
    for i in range(ec):
        for j in range(nb):
            correccion[j].append(cw[p]); p += 1
    assert p == total, "reparto de bloques"
    for j in range(nb):
        assert not any(sindromes(bloques[j] + correccion[j], ec)), "Reed-Solomon"
    datos = "".join(f"{b:08b}" for bl in bloques for b in bl)
    assert datos[:4] == "0100", "modo byte"
    cuenta = 8 if ver < 10 else 16
    largo = int(datos[4:4 + cuenta], 2)
    cuerpo = datos[4 + cuenta:4 + cuenta + 8 * largo]
    texto = bytes(int(cuerpo[i:i + 8], 2) for i in range(0, len(cuerpo), 8)).decode("utf-8")
    return texto, {"version": ver, "mascara": mascara}

URL = "https://mi-mac.cola-pez.ts.net/m/#c=AbCdEfGhIjKlMnOpQrStUv"
casos = [("un carácter", "a"), ("14 bytes (versión 1)", "x" * 14), ("15 bytes (versión 2)", "x" * 15),
         ("el enlace para ligar", URL), ("localhost", "http://localhost:4311/m/#c=AbCdEfGhIjKlMnOpQrStUv"),
         ("acentos y eñes", "Ligar el teléfono de Añá: ¿sí?"), ("84 bytes (versión 5)", "q" * 84),
         ("122 bytes (versión 7, con información de versión)", "7" * 122), ("180 bytes (versión 9)", "ab" * 90),
         ("213 bytes (el máximo, versión 10)", "Z" * 213)]
versiones = set()
for nombre, texto in casos:
    try:
        m = qr.matriz(texto)
        leido, info = leer(m)
        versiones.add(info["version"])
        debe(f"{nombre}: se lee igual", leido == texto)
    except AssertionError as e:
        debe(f"{nombre}: QR válido ({e})", False)
    except Exception as e:
        debe(f"{nombre}: sin errores ({type(e).__name__}: {e})", False)
debe("usa la versión más pequeña en la que cabe", {1, 2, 5, 7, 9, 10} <= versiones)
try:
    debe("14 bytes caben en 21x21 y 15 en 25x25", len(qr.matriz("x" * 14)) == 21 and len(qr.matriz("x" * 15)) == 25)
    debe("el mismo texto da siempre el mismo QR", qr.matriz(URL) == qr.matriz(URL))
    debe("solo ceros y unos", all(c in (0, 1) for fila in qr.matriz(URL) for c in fila))
except Exception as e:
    debe(f"matriz sin errores ({e})", False)
try:
    qr.matriz("x" * 214)
    debe("más de 213 bytes: ValueError", False)
except ValueError:
    debe("más de 213 bytes: ValueError", True)
except Exception as e:
    debe(f"más de 213 bytes: ValueError ({type(e).__name__})", False)
try:
    s = qr.svg(URL)
    n = len(qr.matriz(URL)) + 8
    debe("svg: un <svg> con viewBox del tamaño y borde de 4", s.startswith("<svg") and f'viewBox="0 0 {n} {n}"' in s and s.rstrip().endswith("</svg>"))
    debe("svg: sin scripts, enlaces ni el texto del código", "<script" not in s and "href" not in s and "AbCdEf" not in s)
    debe("svg: fondo claro y módulos oscuros", "#fff" in s.lower() and "#000" in s.lower())
    debe("svg: borde configurable", f'viewBox="0 0 {n - 4} {n - 4}"' in qr.svg(URL, borde=2))
except Exception as e:
    debe(f"svg sin errores ({e})", False)
sys.exit(1 if f else 0)
PY

echo "2. Dirección pública y enlace para ligar (celular)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import celular, puerta
home = os.path.join(os.environ["T"], "dir")
os.makedirs(home)
json.dump({"motor": "claude", "tablero": "https://tablero.example.com"}, open(os.path.join(home, "config.json"), "w"))
try:
    debe("sin dirección: cadena vacía", celular.direccion(home) == "")
    debe("enlace sin dirección: localhost y el puerto", celular.enlace(home, "COD", 4311) == "http://localhost:4311/m/#c=COD")
    debe("guarda el nombre", celular.guardar_direccion(home, "mi-mac.cola-pez.ts.net") == "mi-mac.cola-pez.ts.net")
    debe("lo devuelve", celular.direccion(home) == "mi-mac.cola-pez.ts.net")
    cfg = json.load(open(os.path.join(home, "config.json")))
    debe("queda en celular_hosts y no toca lo demás", cfg.get("celular_hosts") == ["mi-mac.cola-pez.ts.net"] and cfg.get("motor") == "claude" and cfg.get("tablero") == "https://tablero.example.com")
    debe("la puerta acepta ese Host", "mi-mac.cola-pez.ts.net" in puerta.hosts(home, 4311))
    debe("enlace con dirección: https y el código en el fragmento", celular.enlace(home, "COD", 4311) == "https://mi-mac.cola-pez.ts.net/m/#c=COD")
    debe("acepta la URL completa y mayúsculas", celular.guardar_direccion(home, " HTTPS://Otra-Mac.Cola-Pez.ts.net/ ") == "otra-mac.cola-pez.ts.net" and celular.direccion(home) == "otra-mac.cola-pez.ts.net")
    for malo in ("no vale", "a/b", "http://", "x" * 300, "equipo.ts.net/ruta", "user@equipo.ts.net", 7, None, ["a"]):
        try:
            celular.guardar_direccion(home, malo)
            debe(f"rechaza {malo!r:.30}", False)
        except celular.Error as e:
            debe(f"rechaza {malo!r:.30}", e.clave == "direccion_invalida")
    debe("lo inválido no cambió lo guardado", celular.direccion(home) == "otra-mac.cola-pez.ts.net")
    debe("vacío la borra", celular.guardar_direccion(home, "") == "" and celular.direccion(home) == "" and "celular_hosts" not in json.load(open(os.path.join(home, "config.json"))))
    otro = os.path.join(os.environ["T"], "dir-nuevo")
    os.makedirs(otro)
    debe("sin config.json previo también guarda", celular.guardar_direccion(otro, "a.b.ts.net") == "a.b.ts.net" and celular.direccion(otro) == "a.b.ts.net")
except Exception as e:
    debe(f"sin errores ({type(e).__name__}: {e})", False)
sys.exit(1 if f else 0)
PY

echo "3. Página móvil (puerta)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, re, sys, threading, urllib.error, urllib.request
from html.parser import HTMLParser
from http.server import ThreadingHTTPServer
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import celular, puerta
IDIOMAS = ("es", "en", "pt", "fr", "de")
home = os.path.join(os.environ["T"], "pag")
os.makedirs(home)
json.dump({"celular_hosts": ["mi-mac.cola-pez.ts.net"]}, open(os.path.join(home, "config.json"), "w"))
recibido = []
servicios = {"ficha": lambda a: {"agente": a}, "consola": lambda a: "hola", "accion": lambda d: (recibido.append(d), (200, "ok"))[1], "pr": lambda a: (200, {"pr": None})}
AGENTES = [{"agente": "secreto-demo", "apodo": "Apodo-Secreto", "proyecto": "secreto-demo", "viva": True, "estado": "te_necesita", "titulo": "t", "rama": "r", "motor": "claude", "modelo": "m", "edad": 1}]
clase = puerta.crear_manejador(home, lambda: AGENTES, 0, servicios)
srv = ThreadingHTTPServer(("127.0.0.1", 0), clase)
P = srv.server_address[1]
clase.puerto = P
threading.Thread(target=srv.serve_forever, daemon=True).start()
class SinSeguir(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None
abridor = urllib.request.build_opener(SinSeguir)
def pide(ruta, metodo="GET", cuerpo=None, cab=None, host=None):
    datos = json.dumps(cuerpo).encode() if isinstance(cuerpo, (dict, list)) else cuerpo
    r = urllib.request.Request(f"http://127.0.0.1:{P}{ruta}", data=datos, method=metodo)
    for k, v in (cab or {}).items():
        r.add_header(k, v)
    if host:
        r.add_header("Host", host)
    try:
        with abridor.open(r, timeout=10) as resp:
            return resp.status, resp.read().decode(), resp.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers
debe("puerta apagada (nada ligado): la página responde 404", pide("/m/es/")[0] == 404 and pide("/m/app.js")[0] == 404)
codigo = celular.nuevo_codigo(home)

r = pide("/m/", cab={"Accept-Language": "pt-BR,pt;q=0.9,en;q=0.8"})
debe("/m/ redirige al idioma del navegador", r[0] == 302 and r[2].get("Location") == "/m/pt/")
r = pide("/m/", cab={"Accept-Language": "ja,zh;q=0.9"})
debe("/m/ con idioma desconocido: al predeterminado", r[0] == 302 and r[2].get("Location") == "/m/es/")
debe("/m/ avisa de que depende del idioma", "Accept-Language" in (r[2].get("Vary") or ""))
r = pide("/m/en")
debe("/m/en sin barra: 301 a /m/en/", r[0] == 301 and r[2].get("Location") == "/m/en/")
debe("idioma que no existe: 404", pide("/m/xx/")[0] == 404)
debe("Host ajeno: 403", pide("/m/es/", host="malo.example.com")[0] == 403)
debe("Host de la red privada: entra", pide("/m/es/", host="mi-mac.cola-pez.ts.net")[0] == 200)
debe("sigue sin servir el panel de escritorio", pide("/")[0] == 404 and pide("/es/")[0] == 404 and pide("/m/es/lista")[0] == 404)

class Arbol(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.etiquetas, self.texto = [], []
    def handle_starttag(self, etiqueta, attrs):
        self.etiquetas.append((etiqueta, dict(attrs)))
    def handle_data(self, d):
        self.texto.append(d)
paginas = {}
for i in IDIOMAS:
    r = pide(f"/m/{i}/")
    paginas[i] = r[1]
    a = Arbol(); a.feed(r[1])
    ids = {at.get("id") for _, at in a.etiquetas}
    cat = {}
    try:
        cat = json.load(open(os.path.join(os.environ["SRC"], "locales", f"movil.{i}.json"), encoding="utf-8"))
    except Exception:
        pass
    csp = r[2].get("Content-Security-Policy") or ""
    debe(f"{i}: 200, HTML y Content-Language", r[0] == 200 and (r[2].get("Content-Type") or "").startswith("text/html") and r[2].get("Content-Language") == i)
    debe(f"{i}: <html lang> y viewport", ("html", {"lang": i}) in [(e, {"lang": at.get("lang")}) for e, at in a.etiquetas if e == "html"] and any(e == "meta" and at.get("name") == "viewport" for e, at in a.etiquetas))
    debe(f"{i}: las cuatro pantallas", {"pantalla-ligar", "pantalla-agentes", "pantalla-consola", "pantalla-pr"} <= ids)
    debe(f"{i}: caja para escribir, enviar y teclas rápidas", {"caja", "enviar", "teclas", "consola"} <= ids and sum(1 for _, at in a.etiquetas if at.get("data-tecla")) >= 5)
    debe(f"{i}: detener y reanudar", {"detener", "reanudar"} <= ids)
    debe(f"{i}: enlaces a los otros idiomas", all(any(e == "a" and at.get("href") == f"/m/{o}/" for e, at in a.etiquetas) for o in IDIOMAS if o != i))
    debe(f"{i}: herramienta privada: noindex y sin hreflang", any(e == "meta" and at.get("name") == "robots" and "noindex" in (at.get("content") or "") for e, at in a.etiquetas) and "hreflang" not in r[1])
    debe(f"{i}: ni código ni estilos en línea", all(at.get("src") for e, at in a.etiquetas if e == "script") and not any(e == "style" or "style" in at or any(k.startswith("on") for k in at) for e, at in a.etiquetas))
    debe(f"{i}: carga /m/app.js y /m/app.css", any(e == "script" and at.get("src") == "/m/app.js" for e, at in a.etiquetas) and any(e == "link" and at.get("href") == "/m/app.css" for e, at in a.etiquetas))
    debe(f"{i}: CSP estricta", all(p in csp for p in ("default-src 'none'", "script-src 'self'", "style-src 'self'", "connect-src 'self'", "frame-ancestors 'none'", "base-uri 'none'")) and "unsafe" not in csp)
    debe(f"{i}: no se guarda en caché ni se enmarca", r[2].get("Cache-Control") == "no-store" and r[2].get("X-Frame-Options") == "DENY" and r[2].get("Referrer-Policy") == "no-referrer")
    debe(f"{i}: título y textos del catálogo de ese idioma", bool(cat.get("titulo")) and cat.get("titulo") in "".join(a.texto) and cat.get("ligar_titulo", "\0") in "".join(a.texto))
    debe(f"{i}: sin datos de agentes ni el código", "secreto-demo" not in r[1] and "Apodo-Secreto" not in r[1] and codigo not in r[1])
debe("cada idioma tiene su texto", len({re.sub(r'/m/\w\w/|lang="\w\w"', "", p) for p in paginas.values()}) == 5)

base = None
for i in IDIOMAS:
    try:
        cat = json.load(open(os.path.join(os.environ["SRC"], "locales", f"movil.{i}.json"), encoding="utf-8"))
    except Exception as e:
        debe(f"catálogo movil.{i}.json ({e})", False); continue
    base = base or cat
    debe(f"catálogo {i}: mismas claves, sin vacíos y mismos {{huecos}}", set(cat) == set(base) and all(str(v).strip() for v in cat.values())
         and all(sorted(re.findall(r"\{\w+\}", cat[k])) == sorted(re.findall(r"\{\w+\}", base[k])) for k in base if k in cat))
if base:
    debe("el catálogo cubre errores de la API", {"e_sin_credencial", "e_sin_permiso", "e_codigo_invalido", "e_codigo_caducado", "e_agente_sin_ventana", "e_red"} <= set(base))

r = pide("/m/app.js")
debe("app.js: JavaScript, sin caché", r[0] == 200 and "javascript" in (r[2].get("Content-Type") or "") and r[2].get("Cache-Control") == "no-store")
debe("app.js: usa la API y lee el código del fragmento", "/m/api/v1/" in r[1] and "location.hash" in r[1] and "emparejar" in r[1])
debe("app.js: borra el código de la barra de direcciones", "replaceState" in r[1])
debe("app.js: sin innerHTML, eval ni document.write", not re.search(r"innerHTML|outerHTML|insertAdjacentHTML|\beval\(|document\.write|new Function", r[1]))
debe("app.js: sondeo largo de la consola", "espera=" in r[1] and "desde=" in r[1])
debe("app.js: no guarda la credencial", "localStorage" not in r[1] and "sessionStorage" not in r[1] and "document.cookie" not in r[1])
r = pide("/m/app.css")
debe("app.css: CSS", r[0] == 200 and (r[2].get("Content-Type") or "").startswith("text/css"))
debe("app.css: tema oscuro, botones de 44 px y márgenes seguros", "prefers-color-scheme" in r[1] and "44px" in r[1] and "safe-area-inset" in r[1])
debe("los estáticos también exigen Host permitido", pide("/m/app.js", host="malo.example.com")[0] == 403)
debe("POST a la página: no existe", pide("/m/es/", "POST", {})[0] in (404, 405))

# El proxy de la red privada puede entregar Host local y Origin público: la escritura con cookie entra.
r = pide("/m/api/v1/emparejar", "POST", {"codigo": codigo, "nombre": "tel"}, {"Origin": "https://mi-mac.cola-pez.ts.net"})
C = {"Cookie": (r[2].get("Set-Cookie") or "").split(";")[0]}
debe("emparejar con Origin de un nombre permitido", r[0] == 200 and C["Cookie"].startswith("dixi_movil="))
r = pide("/m/api/v1/agentes/secreto-demo/detener", "POST", {}, dict(C, Origin="https://mi-mac.cola-pez.ts.net"))
debe("escritura con cookie y Origin de un nombre permitido: entra", r[0] == 200 and recibido == [{"proyecto": "secreto-demo", "detener": True}])
r = pide("/m/api/v1/agentes/secreto-demo/detener", "POST", {}, dict(C, Origin="https://malo.example.com"))
debe("Origin ajeno: 403 y no llega al panel", r[0] == 403 and len(recibido) == 1)
r = pide("/m/api/v1/agentes/secreto-demo/detener", "POST", {}, C)
debe("cookie sin Origin: 403", r[0] == 403 and len(recibido) == 1)
srv.shutdown()
sys.exit(1 if f else 0)
PY

echo "4. Ajustes › Celular (panel)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys
from html.parser import HTMLParser
sys.path.insert(0, os.environ["SRC"])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
import panel, celular, qr
home = panel.HOME_AG
try:
    c, r = panel.api_celular({"op": "estado"}, "es")
    debe("estado: sin celulares ni dirección", c == 200 and r.get("dispositivos") == [] and r.get("direccion") == "" and r.get("puerto") == 4311)
    c, r = panel.api_celular({"op": "ligar"}, "es")
    debe("ligar: código, enlace, minutos y QR", c == 200 and len(r.get("codigo", "")) >= 22 and r.get("minutos") == 5 and r.get("enlace") == f"http://localhost:4311/m/#c={r['codigo']}")
    debe("ligar: el QR es el del enlace", r.get("svg") == qr.svg(r["enlace"]))
    debe("ligar: el código sirve", celular.canjear(home, r["codigo"], "Pixel")[1]["nombre"] == "Pixel")
    c, r = panel.api_celular({"op": "estado"}, "es")
    d = (r.get("dispositivos") or [{}])[0]
    debe("estado: lista el celular, sin hashes", c == 200 and d.get("nombre") == "Pixel" and "hash" not in json.dumps(r) and d.get("permisos", {}).get("integrar") is False)
    c, r = panel.api_celular({"op": "direccion", "valor": "https://Mi-Mac.cola-pez.ts.net/"}, "es")
    debe("direccion: la guarda normalizada", c == 200 and r.get("direccion") == "mi-mac.cola-pez.ts.net" and celular.direccion(home) == "mi-mac.cola-pez.ts.net")
    c, r = panel.api_celular({"op": "direccion", "valor": "no vale"}, "en")
    debe("direccion inválida: 400 con mensaje en el idioma", c == 400 and r.get("mensaje") == panel.CAT["en"]["cel_direccion_invalida"])
    c, r = panel.api_celular({"op": "ligar"}, "es")
    debe("ligar con dirección: enlace https", c == 200 and r.get("enlace", "").startswith("https://mi-mac.cola-pez.ts.net/m/#c="))
    c, r = panel.api_celular({"op": "quitar", "id": d.get("id")}, "es")
    debe("quitar: lo quita", c == 200 and all(x["id"] != d.get("id") for x in r.get("dispositivos", [{"id": d.get("id")}])))
    debe("quitar uno que no existe: 404", panel.api_celular({"op": "quitar", "id": "nada"}, "es")[0] == 404)
    debe("op desconocida: 400", panel.api_celular({"op": "integrar"}, "es")[0] == 400 and panel.api_celular({}, "es")[0] == 400)
except Exception as e:
    debe(f"api_celular sin errores ({type(e).__name__}: {e})", False)

class Arbol(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.nodos = {}
    def handle_starttag(self, etiqueta, attrs):
        at = dict(attrs)
        if at.get("id"):
            self.nodos[at["id"]] = (etiqueta, at)
for i in ("es", "en", "pt", "fr", "de"):
    a = Arbol(); a.feed(panel.pagina(i))
    n = a.nodos
    tab, pan = n.get("tab-celular", ("", {})), n.get("pan-celular", ("", {}))
    debe(f"{i}: pestaña Celular en Ajustes", tab[0] == "button" and tab[1].get("role") == "tab" and tab[1].get("data-pestana") == "celular" and tab[1].get("aria-controls") == "pan-celular"
         and pan[1].get("role") == "tabpanel" and "hidden" in pan[1] and pan[1].get("aria-labelledby") == "tab-celular")
    debe(f"{i}: ligar, QR, enlace, dirección y lista", {"cel-ligar", "cel-qr", "cel-enlace", "cel-codigo", "cel-direccion", "cel-guardar-direccion", "cel-lista"} <= set(n)
         and n["cel-ligar"][1].get("type") == "button" and n["cel-guardar-direccion"][1].get("type") == "button")
    debe(f"{i}: textos del catálogo", all(panel.CAT[i].get(k) for k in ("config_tab_celular", "cel_ligar", "cel_ayuda", "cel_quitar", "cel_quitar_confirma", "cel_vacio", "cel_direccion", "cel_direccion_ayuda", "cel_direccion_invalida", "cel_caduca", "cel_error")))
fuente = open(os.path.join(os.environ["SRC"], "panel.py"), encoding="utf-8").read()
debe("el panel atiende /api/celular con su token de página", '"/api/celular"' in fuente and "_api_json(api_celular)" in fuente)
debe("el QR se pinta desde el SVG del servidor, no con innerHTML de datos del celular", "cel-qr" in panel.JS and "DOMParser" in panel.JS)
sys.exit(1 if f else 0)
PY

echo "5. Comando dixi-tower celular: dirección y red"
debe() { if [ "$2" = 1 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
CLI="$T/datos-cli"; mkdir -p "$CLI" "$T/bin"
correr() { DIXI_TOWER_HOME="$CLI" DIXI_AGENTES_HOME="$CLI" bash "$SRC/agentes.sh" "$@" 2>&1; }
salida="$(correr celular direccion)"; rc=$?
debe "direccion sin nombre y sin nada guardado: lo dice y sale con 0" "$([ $rc = 0 ] && echo "$salida" | grep -qi 'no address' && echo 1 || echo 0)"
salida="$(correr celular direccion https://Mi-Mac.cola-pez.ts.net/)"; rc=$?
debe "direccion <nombre>: la guarda normalizada" "$([ $rc = 0 ] && echo "$salida" | grep -q 'mi-mac.cola-pez.ts.net' && grep -q '"mi-mac.cola-pez.ts.net"' "$CLI/config.json" && echo 1 || echo 0)"
debe "direccion sin nombre: muestra la guardada" "$(correr phone address | grep -q 'mi-mac.cola-pez.ts.net' && echo 1 || echo 0)"
correr celular direccion 'no vale' >/dev/null; rc=$?
debe "direccion inválida: sale con 1 y no cambia nada" "$([ $rc = 1 ] && grep -q '"mi-mac.cola-pez.ts.net"' "$CLI/config.json" && echo 1 || echo 0)"
salida="$(correr celular ligar)"
debe "ligar imprime el enlace con la dirección y el código" "$(echo "$salida" | grep -Eq 'https://mi-mac\.cola-pez\.ts\.net/m/#c=[A-Za-z0-9_-]{22,}' && echo 1 || echo 0)"
salida="$(PATH="/usr/bin:/bin" correr celular red)"; rc=$?
debe "red sin Tailscale: dice que falta y cómo publicar, sale con 0" "$([ $rc = 0 ] && echo "$salida" | grep -qi 'tailscale' && echo "$salida" | grep -q 'tailscale serve' && echo "$salida" | grep -q '4311' && echo 1 || echo 0)"
printf '#!/bin/sh\nif [ "$1" = status ]; then echo '"'"'{"Self":{"DNSName":"mi-mac.cola-pez.ts.net.","Online":true}}'"'"'; exit 0; fi\necho "llamada inesperada: $*" >> "%s/tailscale.log"; exit 1\n' "$T" > "$T/bin/tailscale"; chmod +x "$T/bin/tailscale"
salida="$(PATH="$T/bin:/usr/bin:/bin" correr phone network)"; rc=$?
debe "red con Tailscale: propone el nombre del equipo" "$([ $rc = 0 ] && echo "$salida" | grep -q 'mi-mac.cola-pez.ts.net' && echo 1 || echo 0)"
debe "red solo consulta: no publica ni cambia Tailscale" "$([ ! -e "$T/tailscale.log" ] && echo 1 || echo 0)"
debe "en español con DIXI_TOWER_LANG=es" "$(DIXI_TOWER_LANG=es PATH="/usr/bin:/bin" correr celular red | grep -qi 'red privada' && echo 1 || echo 0)"
uso="$(correr celular || true)"   # sin subcomando sale con 2 (lo fija tests/celular.sh): se mira solo el texto
debe "la ayuda del comando menciona direccion y red" "$(echo "$uso" | grep -q 'address' && echo "$uso" | grep -q 'network' && echo 1 || echo 0)"

echo "6. Empaquetado, CI y registro de cambios"
debe "el paquete incluye los estáticos de la página" "$(grep -q 'static/\*' "$AQUI/pyproject.toml" && [ -f "$SRC/static/movil.js" ] && [ -f "$SRC/static/movil.css" ] && echo 1 || echo 0)"
debe "la CI corre estas pruebas" "$(grep -q 'tests/celular-pagina.sh' "$AQUI/.github/workflows/ci.yml" && echo 1 || echo 0)"
debe "el CHANGELOG lo anota" "$(sed -n '/## \[Sin publicar\]/,/^## \[[0-9]/p' "$AQUI/CHANGELOG.md" | grep -q 'QR' && echo 1 || echo 0)"

echo
if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "Fallaron $fallos bloques o comprobaciones."; exit 1; fi
