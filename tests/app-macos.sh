#!/usr/bin/env bash
# App de escritorio para macOS (versión ligera): ventana nativa con el panel e ícono en la barra de menú.
#
# Contrato que fijan estas pruebas:
#   panel   GET /api/resumen (solo Host local, sin caché) → {"te_necesita": n, "total": vivos,
#           "agentes": [{"agente", "apodo"}]} con los agentes vivos que te necesitan
#   textos  apps/macos/Resources/locales/{es,en}.json con las mismas claves y sin valores vacíos
#   plist   apps/macos/Info.plist: identificador com.dixi-project.dixi-tower.app, ejecutable DixiTower,
#           versión rellenada por el script, ATS con NSAllowsLocalNetworking, es y en, macOS 13+
#   núcleo  `swift test` del paquete apps/macos (solo macOS con Swift)
#   build   apps/macos/build.sh deja dist/Dixi Tower.app (con la versión del paquete, el ejecutable y los
#           catálogos) y dist/DixiTower-<versión>.dmg (solo macOS)
#
#   tests/app-macos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$AQUI/src/dixi_tower"
APP="$AQUI/apps/macos"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-mac.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export AQUI SRC APP T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-mac-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. GET /api/resumen"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, threading, urllib.request
sys.path.insert(0, os.environ["SRC"])
import panel
from http.server import ThreadingHTTPServer
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
panel.ligero = lambda: [
    {"agente": "sys_SR22", "apodo": "SR22", "viva": True, "estado": "te_necesita"},
    {"agente": "sys_task", "apodo": "", "viva": True, "estado": "trabajando"},
    {"agente": "viejo", "apodo": "", "viva": False, "estado": "cerrado"},
    {"agente": "sys_poleana", "apodo": "", "viva": True, "estado": "te_necesita"},
]
srv = ThreadingHTTPServer(("127.0.0.1", 0), panel.Manejador)
panel.PUERTO = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
def pedir(host=None):
    r = urllib.request.Request(f"http://127.0.0.1:{panel.PUERTO}/api/resumen")
    if host:
        r.add_header("Host", host)
    try:
        with urllib.request.urlopen(r, timeout=5) as resp:
            return resp.status, resp.headers, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, b""
st, cab, cuerpo = pedir()
debe("responde 200 con JSON", st == 200 and cab.get("Content-Type", "").startswith("application/json"))
debe("sin caché", "no-store" in cab.get("Cache-Control", ""))
try:
    d = json.loads(cuerpo)
except Exception:
    d = {}
debe("cuenta a los que te necesitan", d.get("te_necesita") == 2)
debe("total de agentes vivos", d.get("total") == 3)
debe("lista agente y apodo, en orden", d.get("agentes") == [{"agente": "sys_SR22", "apodo": "SR22"}, {"agente": "sys_poleana", "apodo": ""}])
st, _, _ = pedir("evil.example")
debe("Host ajeno → 403", st == 403)
srv.shutdown()
sys.exit(1 if f else 0)
PY

echo "2. Catálogos e Info.plist"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, plistlib, sys
APP = os.environ["APP"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
cat = {}
for i in ("es", "en"):
    try:
        cat[i] = json.load(open(os.path.join(APP, "Resources", "locales", f"{i}.json"), encoding="utf-8"))
    except Exception:
        cat[i] = None
debe("catálogos es y en", all(isinstance(c, dict) and c for c in cat.values()))
if all(cat.values()):
    debe("mismas claves en es y en", set(cat["es"]) == set(cat["en"]))
    debe("sin valores vacíos", all(isinstance(v, str) and v.strip() for c in cat.values() for v in c.values()))
    for clave in ("abrir_panel", "reiniciar_panel", "salir", "te_necesitan", "falta_titulo", "instalar", "arrancando", "no_arranca"):
        if clave not in cat["es"]:
            debe(f"clave {clave}", False)
try:
    p = plistlib.load(open(os.path.join(APP, "Info.plist"), "rb"))
except Exception:
    p = {}
debe("identificador propio (no choca con el servicio)", p.get("CFBundleIdentifier") == "com.dixi-project.dixi-tower.app")
debe("ejecutable DixiTower", p.get("CFBundleExecutable") == "DixiTower")
debe("versión como marcador que rellena el script", p.get("CFBundleShortVersionString") == "@VERSION@")
debe("ATS permite solo la red local", p.get("NSAppTransportSecurity") == {"NSAllowsLocalNetworking": True})
debe("es y en", set(p.get("CFBundleLocalizations", [])) >= {"es", "en"})
debe("macOS 13 o posterior", p.get("LSMinimumSystemVersion") == "13.0")
sys.exit(1 if f else 0)
PY

if [ "$(uname -s)" != Darwin ] || ! command -v swift >/dev/null 2>&1; then
  echo "3-4. (se saltan: requieren macOS con Swift)"
else
  echo "3. Núcleo (swift test)"
  if swift test --package-path "$APP" --scratch-path "$T/build-test" >"$T/swift-test.log" 2>&1; then
    echo "  ok   swift test"
  else
    echo "  FAIL swift test"; tail -n 25 "$T/swift-test.log"; fallos=$((fallos + 1))
  fi

  echo "4. build.sh: .app y .dmg"
  version="$(sed -n 's/^__version__ = "\(.*\)"/\1/p' "$SRC/__init__.py")"
  if DIXI_MACOS_ARCHS="$(uname -m)" DIXI_MACOS_SALIDA="$T/dist" DIXI_MACOS_BUILD="$T/build-app" bash "$APP/build.sh" >"$T/build.log" 2>&1; then
    a="$T/dist/Dixi Tower.app/Contents"
    ok() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
    ok "ejecutable" "[ -x '$a/MacOS/DixiTower' ]"
    ok "versión $version en Info.plist" "[ \"\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' '$a/Info.plist')\" = '$version' ]"
    ok "catálogos dentro" "[ -f '$a/Resources/locales/es.json' ] && [ -f '$a/Resources/locales/en.json' ]"
    ok "ícono" "[ -f '$a/Resources/AppIcon.icns' ]"
    ok "dmg" "[ -f '$T/dist/DixiTower-$version.dmg' ] && hdiutil imageinfo '$T/dist/DixiTower-$version.dmg' >/dev/null"
  else
    echo "  FAIL build.sh"; tail -n 25 "$T/build.log"; fallos=$((fallos + 1))
  fi
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
