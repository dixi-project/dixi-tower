#!/usr/bin/env bash
# Pestaña «Pruebas»: correr las pruebas del proyecto en el worktree del agente desde el panel.
#
# Contrato que fijan estas pruebas:
#   pruebas.py  detectar(raiz) → comando según el proyecto: package.json con script test real →
#               «npm test»; Makefile con objetivo test → «make test»; pyproject.toml, pytest.ini o
#               una carpeta tests/ con test_*.py → «python3 -m pytest»; go.mod → «go test ./...»;
#               Cargo.toml → «cargo test»; composer.json con script test → «composer test»; si no, "".
#               comando_guardado(proyecto) / guardar_comando(proyecto, cmd): uno por proyecto, una
#               línea, como mucho 500 caracteres (si no, ValueError).
#               correr(agente, raiz, cmd) → 202 (ya corriendo → 409); estado(agente) → {estado:
#               nada|corriendo|ok|fallo|detenida|interrumpida, codigo, comando, inicio, fin, salida}
#               con la salida combinada, como mucho SALIDA_MAX caracteres (los últimos);
#               detener(agente) termina el grupo de procesos; tope MAX_SEGUNDOS.
#               Un estado «corriendo» de otra ejecución del panel (sin proceso) pasa a interrumpida.
#   panel       api_pruebas(datos, idioma) para POST /api/pruebas {agente, op: estado|correr|detener,
#               comando}: estado trae también comando (guardado o detectado) y detectado; correr
#               guarda el comando del proyecto
#   html        quinta pestaña #pb-pestana y <aside id="pruebas"> con #pb-t, #pb-comando, #pb-correr,
#               #pb-salida; claves pb_* en los 5 idiomas
#   js          pbMostrar se turna con las otras cuatro; «Pasar al agente» envía
#               accion({proyecto:sel,texto:mensajeFallo(pbT.pb_mensaje_fallo, comando, salida)})
#
#   tests/pruebas-panel.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-pruebas.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-pb-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/wt"
printf 'test:\n\t@echo probando\n' > "$T/wt/Makefile"
echo "{\"worktree\": \"$T/wt\", \"proyecto\": \"mi-app\"}" > "$T/datos/estado/mi-app.json"
fallos=0

echo "1. pruebas.py"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, time
sys.path.insert(0, os.environ["SRC"])
try:
    import pruebas
except ImportError:
    print("  FAIL falta el módulo pruebas.py"); sys.exit(1)
T = os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def carpeta(nombre, archivos):
    d = os.path.join(T, "det", nombre); os.makedirs(d, exist_ok=True)
    for ruta, texto in archivos.items():
        os.makedirs(os.path.dirname(os.path.join(d, ruta)), exist_ok=True)
        open(os.path.join(d, ruta), "w").write(texto)
    return d
D = pruebas.detectar
debe("npm test con un script test real", D(carpeta("npm", {"package.json": json.dumps({"scripts": {"test": "jest"}})})) == "npm test")
debe("sin el script por defecto de npm init", D(carpeta("npm0", {"package.json": json.dumps({"scripts": {"test": "echo \"Error: no test specified\" && exit 1"}})})) == "")
debe("make test", D(carpeta("make", {"Makefile": "build:\n\ttrue\ntest: build\n\ttrue\n"})) == "make test")
debe("pytest por pyproject.toml", D(carpeta("py", {"pyproject.toml": "[project]\nname='x'\n"})) == "python3 -m pytest")
debe("pytest por tests/test_*.py", D(carpeta("py2", {"tests/test_a.py": "def test_a(): pass\n"})) == "python3 -m pytest")
debe("go, cargo y composer", D(carpeta("go", {"go.mod": "module x\n"})) == "go test ./..." and D(carpeta("rs", {"Cargo.toml": "[package]\n"})) == "cargo test"
     and D(carpeta("php", {"composer.json": json.dumps({"scripts": {"test": "phpunit"}})})) == "composer test")
debe("nada reconocible → vacío", D(carpeta("nada", {"README.md": "hola"})) == "")
pruebas.guardar_comando("mi-app", "make test VERBOSE=1")
debe("comando guardado por proyecto", pruebas.comando_guardado("mi-app") == "make test VERBOSE=1" and pruebas.comando_guardado("otro") == "")
for malo in ("a\nb", "x" * 501):
    try:
        pruebas.guardar_comando("mi-app", malo); bien = False
    except ValueError:
        bien = True
    debe("rechaza " + ("varias líneas" if "\n" in malo else "más de 500 caracteres"), bien)
def esperar(agente, s=20):
    for _ in range(s * 10):
        e = pruebas.estado(agente)
        if e["estado"] != "corriendo":
            return e
        time.sleep(0.1)
    return pruebas.estado(agente)
debe("sin ejecuciones → nada", pruebas.estado("mi-app")["estado"] == "nada")
debe("correr → 202", pruebas.correr("mi-app", T + "/wt", "echo uno; echo dos >&2; exit 0")[0] == 202)
e = esperar("mi-app")
debe("termina ok con la salida combinada y el código", e["estado"] == "ok" and e["codigo"] == 0 and "uno" in e["salida"] and "dos" in e["salida"] and e["fin"] >= e["inicio"])
pruebas.correr("mi-app", T + "/wt", "echo roto; exit 3")
e = esperar("mi-app")
debe("termina en fallo con su código", e["estado"] == "fallo" and e["codigo"] == 3 and "roto" in e["salida"])
pruebas.correr("mi-app", T + "/wt", "pwd")
debe("corre en el worktree del agente", esperar("mi-app")["salida"].strip().endswith("/wt"))
pruebas.correr("mi-app", T + "/wt", "sleep 30")
debe("mientras corre, otro correr → 409", pruebas.correr("mi-app", T + "/wt", "true")[0] == 409)
debe("detener la para", pruebas.detener("mi-app")[0] == 200 and esperar("mi-app", 5)["estado"] == "detenida")
pruebas.correr("mi-app", T + "/wt", "python3 -c \"print('x' * 200000)\"")
e = esperar("mi-app")
debe("la salida se recorta a SALIDA_MAX", len(e["salida"]) <= pruebas.SALIDA_MAX and 1000 <= pruebas.SALIDA_MAX <= 20000)
debe("tope de tiempo razonable", 60 <= pruebas.MAX_SEGUNDOS <= 7200)
# Un estado «corriendo» que dejó otra ejecución del panel, sin proceso, pasa a interrumpida.
ruta = pruebas.ruta_estado("viejo")
os.makedirs(os.path.dirname(ruta), exist_ok=True)
json.dump({"estado": "corriendo", "comando": "make test", "inicio": 1, "fin": 0, "codigo": None}, open(ruta, "w"))
debe("corriendo huérfano → interrumpida", pruebas.estado("viejo")["estado"] == "interrumpida")
sys.exit(1 if f else 0)
PY

echo "2. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys, time
sys.path.insert(0, os.environ["SRC"])
import panel
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(panel.JS)
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
api = getattr(panel, "api_pruebas", lambda d, i: (0, {}))
c, r = api({"agente": "mi-app", "op": "estado"}, "es")
debe("estado trae el comando guardado del proyecto y el detectado", c == 200 and r.get("comando") == "make test VERBOSE=1" and r.get("detectado") == "make test")
c, r = api({"agente": "mi-app", "op": "correr", "comando": "make test"}, "es")
debe("correr → 202 y guarda el comando del proyecto", c == 202 and api({"agente": "mi-app", "op": "estado"}, "es")[1].get("comando") == "make test")
for _ in range(100):
    c, r = api({"agente": "mi-app", "op": "estado"}, "es")
    if r.get("estado") != "corriendo":
        break
    time.sleep(0.1)
debe("y termina ok con la salida de make", r.get("estado") == "ok" and "probando" in r.get("salida", ""))
c, r = api({"agente": "mi-app", "op": "correr", "comando": "a\nb"}, "es")
debe("comando inválido → 400 con mensaje traducido", c == 400 and r.get("mensaje") == panel.CAT["es"].get("pb_comando_invalido", "-"))
debe("agente desconocido → 404", api({"agente": "otro", "op": "estado"}, "es")[0] == 404)
debe("op desconocida → 400", api({"agente": "mi-app", "op": "borrar"}, "es")[0] == 400)
CLAVES = ("pb_boton", "pb_pestana_aria", "pb_titulo", "pb_plegar", "pb_ayuda", "pb_comando", "pb_correr", "pb_detener",
          "pb_estado_nada", "pb_estado_corriendo", "pb_estado_ok", "pb_estado_fallo", "pb_estado_detenida",
          "pb_estado_interrumpida", "pb_sin_comando", "pb_comando_invalido", "pb_ocupado", "pb_error", "pb_pasar",
          "pb_enviado", "pb_mensaje_fallo", "pb_duracion")
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    p = h[h.index('<div class="pestanas">'):]; p = p[:p.index("</div>")]
    ok = ok and 'id="pb-pestana"' in p and 'aria-controls="pruebas"' in p
    m = re.search(r'<aside id="pruebas"[^>]*>(.*?)</aside>', h, re.S)
    ok = ok and bool(m) and all(f'id="{x}"' in m.group(1) for x in ("pb-t", "pb-comando", "pb-correr", "pb-salida"))
    ok = ok and all(panel.CAT[i].get(k) for k in CLAVES) and "{log}" in panel.CAT[i].get("pb_mensaje_fallo", "") and "{check}" in panel.CAT[i].get("pb_mensaje_fallo", "")
    if not ok:
        print("         | falla en", i); break
debe("pestaña, panel y claves pb_* en los 5 idiomas", ok)
js = panel.JS.replace(" ", "")
def cuerpo(nombre):
    i = js.find("function" + nombre + "(")
    return js[i:js.find("\nfunction", i + 5)] if i >= 0 else ""
debe("pbMostrar cierra las otras cuatro", all(x in cuerpo("pbMostrar") for x in ("shMostrar(false", "arMostrar(false", "cbMostrar(false", "prMostrar(false")))
debe("abrir cualquiera de las otras cierra Pruebas", all("pbMostrar(false" in cuerpo(n) for n in ("shMostrar", "arMostrar", "cbMostrar", "prMostrar")))
debe("habla con /api/pruebas", "fetch('/api/pruebas'" in js)
debe("«Pasar al agente» envía la salida con mensajeFallo", "accion({proyecto:sel,texto:mensajeFallo(pbT.pb_mensaje_fallo," in js)
sys.exit(1 if f else 0)
PY

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
