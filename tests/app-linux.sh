#!/usr/bin/env bash
# App de escritorio para Linux (GTK + WebKitGTK, .deb y AppImage): lógica pura y empaquetado.
#
# Contrato que fijan estas pruebas (sin GTK: el módulo se importa sin `gi`):
#   apps/linux/dixi_tower_app.py
#     buscar_dixi_tower(path, home)  ruta del ejecutable `dixi-tower`: primero en PATH y luego en
#                                    ~/.local/bin, /usr/local/bin y /usr/bin; None si no está
#     decidir_paso(ejecutable, responde)  "asistente" si falta dixi-tower, "arrancar" si el panel
#                                    no responde, "ventana" si responde
#     panel_responde(url)            True solo si GET {url}api/salud devuelve JSON con ok: true
#     esperar_panel(sonda, tope, ...) reintenta la sonda hasta el tope (sin dormir de verdad aquí)
#     es_externo(uri)                False para http://localhost:4310 y 127.0.0.1:4310; True para
#                                    el resto de http(s) y mailto (se abren en el navegador)
#     orden_instalacion(buscar)      ["uv","tool","install","dixi-tower"] si hay uv; si no, pipx;
#                                    si no hay ninguno, None
#     idioma(env)                    "es" o "en" según DIXI_TOWER_LANG, LC_ALL, LC_MESSAGES, LANG;
#                                    respaldo inglés
#     textos(lang)                   catálogo del idioma con respaldo por clave al inglés
#     --paso                         imprime el paso decidido sin abrir ventanas
#   apps/linux/locales/{es,en}.json  mismas claves, sin vacíos
#   apps/linux/dixi-tower.desktop    entrada válida con Name[es] y Comment[es]
#   apps/linux/build-deb.sh          .deb en dist/ con la versión de __init__.py y el Depends pedido
#   apps/linux/build-appimage.sh     AppDir con AppRun; con APPIMAGETOOL=no no busca la herramienta
#
#   tests/app-linux.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$AQUI/apps/linux"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-app-linux.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export AQUI APP T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" LANG=en_US.UTF-8
unset DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Lógica pura (sin GTK)"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import http.server, json, os, stat, subprocess, sys, threading
APP, T = os.environ["APP"], os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
debe("existe apps/linux/dixi_tower_app.py", os.path.isfile(os.path.join(APP, "dixi_tower_app.py")))
if f:
    sys.exit(1)
sys.path.insert(0, APP)
import dixi_tower_app as a
debe("importar el módulo no carga gi (GTK)", "gi" not in sys.modules)

def ejecutable(ruta):
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    with open(ruta, "w") as fh:
        fh.write("#!/bin/sh\necho falso\n")
    os.chmod(ruta, 0o755)
    return ruta

casa = os.path.join(T, "casa-busqueda")
en_path = ejecutable(os.path.join(T, "bin-path", "dixi-tower"))
local = ejecutable(os.path.join(casa, ".local", "bin", "dixi-tower"))
vacio = os.path.join(T, "vacio"); os.makedirs(vacio, exist_ok=True)
debe("busca primero en PATH", a.buscar_dixi_tower(path=os.path.dirname(en_path) + os.pathsep + vacio, home=casa) == en_path)
debe("si no está en PATH, mira ~/.local/bin", a.buscar_dixi_tower(path=vacio, home=casa) == local)
os.chmod(local, 0o644)
otra = os.path.join(T, "casa-sin")
r = a.buscar_dixi_tower(path=vacio, home=casa)
debe("un archivo sin permiso de ejecución no cuenta", r != local)
debe("sin dixi-tower en ningún sitio → None (o uno del sistema en /usr)", r is None or r.startswith(("/usr/local/bin/", "/usr/bin/")))

debe("falta dixi-tower → asistente", a.decidir_paso(None, False) == "asistente")
debe("falta dixi-tower aunque algo responda → asistente", a.decidir_paso(None, True) == "asistente")
debe("panel que no responde → arrancar", a.decidir_paso("/x/dixi-tower", False) == "arrancar")
debe("panel que responde → ventana", a.decidir_paso("/x/dixi-tower", True) == "ventana")

# Servidor de salud falso en un puerto libre
respuesta = {"cuerpo": b'{"ok": true, "version": "0.0.0"}', "codigo": 200}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/api/salud":
            self.send_response(respuesta["codigo"]); self.send_header("Content-Type", "application/json")
            self.end_headers(); self.wfile.write(respuesta["cuerpo"])
        else:
            self.send_response(404); self.end_headers()
    def log_message(self, *a): pass
srv = http.server.HTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
url = "http://127.0.0.1:%d/" % srv.server_address[1]
debe("panel_responde: ok true → True", a.panel_responde(url) is True)
respuesta["cuerpo"] = b'{"ok": false}'
debe("panel_responde: ok false → False", a.panel_responde(url) is False)
respuesta["cuerpo"] = b'no es json'
debe("panel_responde: respuesta que no es JSON → False", a.panel_responde(url) is False)
respuesta["cuerpo"], respuesta["codigo"] = b'{"ok": true}', 500
debe("panel_responde: error HTTP → False", a.panel_responde(url) is False)
srv.shutdown(); srv.server_close()
debe("panel_responde: nadie escuchando → False", a.panel_responde(url, timeout=1) is False)

reloj = {"t": 0.0}
intentos = []
def sonda_tarde():
    intentos.append(1); return len(intentos) >= 3
ok = a.esperar_panel(sonda_tarde, tope=30, intervalo=1, reloj=lambda: reloj["t"], dormir=lambda s: reloj.__setitem__("t", reloj["t"] + s))
debe("esperar_panel: devuelve True en cuanto responde", ok is True and len(intentos) == 3)
reloj["t"] = 0.0
ok = a.esperar_panel(lambda: False, tope=10, intervalo=1, reloj=lambda: reloj["t"], dormir=lambda s: reloj.__setitem__("t", reloj["t"] + s))
debe("esperar_panel: con tope, se rinde (False)", ok is False and reloj["t"] <= 11)

debe("es_externo: el panel por localhost no es externo", a.es_externo("http://localhost:4310/es/") is False)
debe("es_externo: el panel por 127.0.0.1 no es externo", a.es_externo("http://127.0.0.1:4310/api/salud") is False)
debe("es_externo: github.com es externo", a.es_externo("https://github.com/dixi-project/dixi-tower") is True)
debe("es_externo: otro puerto de localhost es externo", a.es_externo("http://localhost:3000/") is True)
debe("es_externo: mailto es externo", a.es_externo("mailto:hola@example.com") is True)
debe("es_externo: about:blank no es externo", a.es_externo("about:blank") is False)

debe("orden_instalacion: con uv → uv tool install",
     a.orden_instalacion(lambda n: "/u/" + n if n in ("uv", "pipx") else None) == ["/u/uv", "tool", "install", "dixi-tower"])
debe("orden_instalacion: solo pipx → pipx install",
     a.orden_instalacion(lambda n: "/p/pipx" if n == "pipx" else None) == ["/p/pipx", "install", "dixi-tower"])
debe("orden_instalacion: sin uv ni pipx → None", a.orden_instalacion(lambda n: None) is None)

debe("idioma: LANG=es_MX.UTF-8 → es", a.idioma({"LANG": "es_MX.UTF-8"}) == "es")
debe("idioma: LANG=en_US.UTF-8 → en", a.idioma({"LANG": "en_US.UTF-8"}) == "en")
debe("idioma: LC_ALL manda sobre LANG", a.idioma({"LC_ALL": "es_ES.UTF-8", "LANG": "en_US.UTF-8"}) == "es")
debe("idioma: LC_MESSAGES manda sobre LANG", a.idioma({"LC_MESSAGES": "en_GB", "LANG": "es_ES"}) == "en")
debe("idioma: DIXI_TOWER_LANG manda sobre todo", a.idioma({"DIXI_TOWER_LANG": "es", "LC_ALL": "en_US"}) == "es")
debe("idioma: idioma no soportado → en", a.idioma({"LANG": "de_DE.UTF-8"}) == "en")
debe("idioma: C o vacío → en", a.idioma({"LANG": "C"}) == "en" and a.idioma({}) == "en")

es = json.load(open(os.path.join(APP, "locales", "es.json"), encoding="utf-8"))
en = json.load(open(os.path.join(APP, "locales", "en.json"), encoding="utf-8"))
debe("catálogos es/en con las mismas claves", set(es) == set(en) and len(es) > 0)
debe("catálogos sin textos vacíos", all(isinstance(v, str) and v.strip() for v in list(es.values()) + list(en.values())))
debe("textos('es') es el catálogo español", a.textos("es") == es)
debe("textos('xx') cae a inglés", a.textos("xx") == en)

# --paso de punta a punta: sin dixi-tower y sin panel
env = dict(os.environ, PATH=vacio + os.pathsep + "/usr/bin:/bin", HOME=otra, DIXI_TOWER_APP_PANEL="http://127.0.0.1:9/")
r = subprocess.run([sys.executable, "-B", os.path.join(APP, "dixi_tower_app.py"), "--paso"], capture_output=True, text=True, env=env)
esperado = "asistente" if not a.buscar_dixi_tower(path=env["PATH"], home=otra) else "arrancar"
debe("--paso sin dixi-tower ni panel → %s" % esperado, r.returncode == 0 and r.stdout.strip() == esperado)
env["PATH"] = os.path.dirname(en_path) + os.pathsep + "/usr/bin:/bin"
r = subprocess.run([sys.executable, "-B", os.path.join(APP, "dixi_tower_app.py"), "--paso"], capture_output=True, text=True, env=env)
debe("--paso con dixi-tower y panel apagado → arrancar", r.returncode == 0 and r.stdout.strip() == "arrancar")
sys.exit(1 if f else 0)
PY

echo "2. Archivo .desktop"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, shutil, subprocess, sys
APP = os.environ["APP"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
ruta = os.path.join(APP, "dixi-tower.desktop")
debe("existe apps/linux/dixi-tower.desktop", os.path.isfile(ruta))
if f:
    sys.exit(1)
lineas = [l.rstrip("\n") for l in open(ruta, encoding="utf-8")]
debe("empieza por [Desktop Entry]", next(l for l in lineas if l.strip() and not l.startswith("#")) == "[Desktop Entry]")
claves = dict(l.split("=", 1) for l in lineas if "=" in l and not l.startswith("#"))
for k, v in (("Type", "Application"), ("Icon", "dixi-tower"), ("Terminal", "false")):
    debe(f"{k}={v}", claves.get(k) == v)
for k in ("Name", "Name[es]", "Comment", "Comment[es]", "Exec", "Categories"):
    debe(f"tiene {k}", bool(claves.get(k, "").strip()))
debe("Exec lanza dixi-tower-app", claves.get("Exec", "").split()[0:1] == ["dixi-tower-app"])
debe("Categories termina en ';'", claves.get("Categories", "").endswith(";"))
debe("Comment[es] distinto del inglés", claves.get("Comment[es]") != claves.get("Comment"))
if shutil.which("desktop-file-validate"):
    r = subprocess.run(["desktop-file-validate", ruta], capture_output=True, text=True)
    debe("desktop-file-validate sin errores: " + (r.stdout + r.stderr).strip(), r.returncode == 0 and "error" not in (r.stdout + r.stderr).lower())
else:
    print("  skip desktop-file-validate no está instalado (validación estructural hecha arriba)")
sys.exit(1 if f else 0)
PY

echo "3. Paquete .deb"
if [ ! -x "$APP/build-deb.sh" ]; then
  echo "  FAIL apps/linux/build-deb.sh no existe o no es ejecutable"; fallos=$((fallos + 1))
elif ! command -v dpkg-deb >/dev/null 2>&1; then
  echo "  skip dpkg-deb no está instalado en este sistema (la CI de Ubuntu sí lo corre)"
else
  python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, subprocess, sys
AQUI, APP, T = os.environ["AQUI"], os.environ["APP"], os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
version = re.search(r'__version__\s*=\s*"([^"]+)"', open(os.path.join(AQUI, "src", "dixi_tower", "__init__.py")).read()).group(1)
dist = os.path.join(T, "dist")
r = subprocess.run([os.path.join(APP, "build-deb.sh")], capture_output=True, text=True, env=dict(os.environ, DIST=dist))
debe("build-deb.sh termina bien" + ("" if r.returncode == 0 else ": " + r.stderr[-400:]), r.returncode == 0)
debs = [n for n in os.listdir(dist)] if os.path.isdir(dist) else []
debs = [n for n in debs if n.endswith(".deb")]
debe("deja un .deb en dist/", len(debs) == 1)
if debs:
    deb = os.path.join(dist, debs[0])
    campo = lambda c: subprocess.run(["dpkg-deb", "-f", deb, c], capture_output=True, text=True).stdout.strip()
    debe(f"Version = {version}", campo("Version") == version)
    debe("Package = dixi-tower-app", campo("Package") == "dixi-tower-app")
    deps = [d.strip() for d in campo("Depends").split(",")]
    for d in ("python3", "python3-gi", "gir1.2-gtk-3.0", "tmux", "git"):
        debe(f"Depends incluye {d}", d in deps)
    debe("Depends: gir1.2-webkit2-4.1 | gir1.2-webkit2-4.0",
         any(re.fullmatch(r"gir1\.2-webkit2-4\.1\s*\|\s*gir1\.2-webkit2-4\.0", d) for d in deps))
    debe("el nombre lleva la versión", version in debs[0])
    contenido = subprocess.run(["dpkg-deb", "-c", deb], capture_output=True, text=True).stdout
    for ruta in ("./usr/bin/dixi-tower-app", "./usr/share/applications/dixi-tower.desktop",
                 "./usr/share/icons/hicolor/scalable/apps/dixi-tower.svg",
                 "./usr/share/dixi-tower-app/dixi_tower_app.py",
                 "./usr/share/dixi-tower-app/locales/es.json", "./usr/share/dixi-tower-app/locales/en.json"):
        debe(f"contiene {ruta}", ruta in contenido)
    linea = next((l for l in contenido.splitlines() if l.endswith("./usr/bin/dixi-tower-app")), "")
    debe("usr/bin/dixi-tower-app es ejecutable", linea.startswith("-rwx"))
sys.exit(1 if f else 0)
PY
fi

echo "4. AppDir para AppImage"
if [ ! -x "$APP/build-appimage.sh" ]; then
  echo "  FAIL apps/linux/build-appimage.sh no existe o no es ejecutable"; fallos=$((fallos + 1))
else
  python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, subprocess, sys
APP, T = os.environ["APP"], os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
dist = os.path.join(T, "dist-appimage")
r = subprocess.run([os.path.join(APP, "build-appimage.sh")], capture_output=True, text=True,
                   env=dict(os.environ, DIST=dist, APPIMAGETOOL="no"))
debe("build-appimage.sh con APPIMAGETOOL=no termina bien" + ("" if r.returncode == 0 else ": " + r.stderr[-400:]), r.returncode == 0)
appdir = os.path.join(dist, "DixiTower.AppDir")
debe("deja el AppDir en dist/", os.path.isdir(appdir))
apprun = os.path.join(appdir, "AppRun")
debe("AppRun existe y es ejecutable", os.path.isfile(apprun) and os.access(apprun, os.X_OK))
debe("AppRun lanza dixi_tower_app.py con python3", "python3" in open(apprun).read() and "dixi_tower_app.py" in open(apprun).read() if os.path.isfile(apprun) else False)
for n in ("dixi-tower.desktop", "dixi-tower.svg", "usr/share/dixi-tower-app/dixi_tower_app.py",
          "usr/share/dixi-tower-app/locales/es.json", "usr/share/dixi-tower-app/locales/en.json"):
    debe(f"AppDir contiene {n}", os.path.isfile(os.path.join(appdir, n)))
debe("avisa de que no generó el .AppImage", "appimagetool" in (r.stdout + r.stderr))
debe("no hay .AppImage sin la herramienta", not any(n.endswith(".AppImage") for n in os.listdir(dist)) if os.path.isdir(dist) else True)
sys.exit(1 if f else 0)
PY
fi

echo "5. Sintaxis de los scripts"
for s in build-deb.sh build-appimage.sh descargar-appimagetool.sh; do
  if [ -f "$APP/$s" ] && bash -n "$APP/$s"; then echo "  ok   bash -n $s"; else echo "  FAIL bash -n $s"; fallos=$((fallos + 1)); fi
done

echo "6. La CI de cada PR construye, instala y arranca los paquetes"
python3 - "$AQUI/.github/workflows/ci.yml" "$AQUI/.github/workflows/release.yml" <<'PY' || fallos=$((fallos + 1))
import re, sys
ci, rel = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
m = re.search(r"(?ms)^  app-linux:\n(.*?)(?=^  [a-z][a-z-]*:\n|\Z)", ci)
j = m.group(1) if m else ""
debe("ci.yml tiene el trabajo app-linux", bool(m))
debe("app-linux corre en ubuntu", "runs-on: ubuntu" in j)
debe("app-linux tiene límite de tiempo", "timeout-minutes:" in j)
debe("app-linux corre tests/linux-paquetes.sh", "tests/linux-paquetes.sh" in j)
debe("app-linux descarga appimagetool con el script compartido", "apps/linux/descargar-appimagetool.sh" in j)
debe("app-linux usa appimagetool sin FUSE", "APPIMAGE_EXTRACT_AND_RUN" in j)
debe("app-linux deja los paquetes del PR como artefacto", "upload-artifact" in j and "app-linux-prueba" in j)
debe("la Release descarga appimagetool con el mismo script", "apps/linux/descargar-appimagetool.sh" in rel)
sys.exit(1 if f else 0)
PY

if [ "$fallos" -eq 0 ]; then echo "app-linux: todo bien"; else echo "app-linux: $fallos bloque(s) con fallos"; exit 1; fi
