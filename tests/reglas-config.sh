#!/usr/bin/env bash
# Reglas del agente administrables desde Configuración › Reglas.
#
# Contrato que fijan estas pruebas:
#   config   leer_reglas_propias() → texto de ~/.dixi-tower/reglas.md ("" si no existe);
#            guardar_reglas_propias(texto) lo escribe (vacío → borra el archivo); más de
#            MAX_REGLAS caracteres → ValueError("p_reglas_largas")
#   panel    datos_config() trae "reglas"; guardar_config global con "reglas" las guarda; desde
#            los Ajustes de un agente no se tocan; demasiado largas → 400 con p_reglas_largas;
#            /api/accion acepta cuerpos de hasta ACCION_MAX (≥ 60000) bytes
#   html     Configuración › Agentes termina con <section id="aj-reglas-sec"> (no se añade otra
#            pestaña: la configuración sigue con 3) con <textarea id="aj-reglas"> y, de solo
#            lectura, las reglas base de Dixi Tower del idioma de la página en
#            <details id="aj-reglas-base">; claves reglas_* en los 5 idiomas
#   js       al abrir Configuración se rellena #aj-reglas con d.reglas; la sección se oculta en los
#            Ajustes de un agente; al guardar la global se envía `reglas`
#   arranque las reglas propias se siguen sumando a las de cada agente (config.ruta_reglas_propias)
#
#   tests/reglas-config.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-reglas.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" DIXI_TOWER_SESSION="dixi-tower-reglas-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/proyectos"
echo '{"worktree": "/tmp"}' > "$T/datos/estado/mi-app.json"

python3 -B - <<'PY'
import html, json, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import config, panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
ruta = os.path.join(os.environ["T"], "datos", "reglas.md")
leer = getattr(config, "leer_reglas_propias", lambda: None)
guardar = getattr(config, "guardar_reglas_propias", None)

print("1. Configuración")
debe("sin archivo, reglas vacías", leer() == "")
if guardar:
    guardar("## Mis reglas\n\n- Puedes aceptar tareas del tablero.\n")
debe("se guardan en reglas.md", os.path.exists(ruta) and "aceptar tareas" in open(ruta, encoding="utf-8").read())
debe("y se leen", "aceptar tareas" in (leer() or ""))
try:
    guardar("x" * (getattr(config, "MAX_REGLAS", 0) + 1)); largo = False
except ValueError as ex:
    largo = ex.args[:1] == ("p_reglas_largas",)
except Exception:
    largo = False
debe("demasiado largas → ValueError p_reglas_largas", largo and getattr(config, "MAX_REGLAS", 0) >= 10000)
if guardar:
    guardar("   \n")
debe("vacías → se borra el archivo", not os.path.exists(ruta))

print("2. Panel")
debe("datos_config() trae las reglas", "reglas" in panel.datos_config())
c = panel.config.global_()
r = panel.accion({"guardar_config": True, "agente": None, "config": c, "reglas": "- Regla nueva", "_idioma": "es"})
debe("guardar la global con reglas las escribe", r[0] == 200 and os.path.exists(ruta) and "Regla nueva" in open(ruta, encoding="utf-8").read())
ca = panel.config.de_agente("mi-app")
r = panel.accion({"guardar_config": True, "agente": "mi-app", "config": ca, "reglas": "- Otra", "_idioma": "es"})
debe("desde los Ajustes de un agente no se tocan", r[0] == 200 and "Regla nueva" in open(ruta, encoding="utf-8").read())
r = panel.accion({"guardar_config": True, "agente": None, "config": c, "reglas": "x" * 10 ** 6, "_idioma": "es"})
debe("demasiado largas → 400 con mensaje", r[0] == 400 and r[1] == panel.CAT["es"].get("p_reglas_largas", "-"))
debe("/api/accion acepta cuerpos de hasta ACCION_MAX ≥ 60000", getattr(panel, "ACCION_MAX", 0) >= 60000 and "largo > ACCION_MAX" in open(panel.__file__, encoding="utf-8").read())

print("3. HTML y JS")
CLAVES = ("reglas_titulo", "reglas_label", "reglas_ayuda", "reglas_base", "reglas_base_ayuda", "p_reglas_largas")
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    a = h[h.index('id="pan-agentes"'):]; a = a[:a.index('role="tabpanel"', 10)]
    ok = ok and h.count('role="tab"') == 3
    m = re.search(r'<section id="aj-reglas-sec"[^>]*>(.*?)</details>', a, re.S)
    ok = ok and bool(m) and re.search(r'<textarea[^>]*id="aj-reglas"', m.group(1)) is not None
    base = re.search(r'<details id="aj-reglas-base"[^>]*>(.*?)$', m.group(1), re.S) if m else None
    nombre = "worker-prompt.md" if i == "es" else f"worker-prompt.{i}.md"
    if not os.path.exists(os.path.join(os.environ["SRC"], nombre)):
        nombre = "worker-prompt.en.md"
    primera = open(os.path.join(os.environ["SRC"], nombre), encoding="utf-8").read().strip().splitlines()[0]
    ok = ok and bool(base) and html.escape(primera) in base.group(1)
    ok = ok and all(panel.CAT[i].get(k) for k in CLAVES)
    if not ok:
        print("         | falla en", i); break
debe("sección Reglas en Configuración › Agentes con editor y las reglas base de su idioma; claves en los 5 idiomas", ok)
js = panel.JS.replace(" ", "")
debe("al abrir se rellena con d.reglas", "$('aj-reglas').value=d.reglas" in js)
debe("se oculta en los Ajustes de un agente", "$('aj-reglas-sec').hidden=!!agente" in js)
debe("al guardar la global se envían", re.search(r"reglas:\$\('aj-reglas'\)\.value", js) is not None)
arr = open(os.path.join(os.environ["SRC"], "arranque.py"), encoding="utf-8").read()
debe("arranque sigue sumando las reglas propias", "config.ruta_reglas_propias()" in arr)
print("\nTodo pasó." if not f else "\nHubo fallos.")
sys.exit(1 if f else 0)
PY
