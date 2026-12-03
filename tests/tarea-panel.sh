#!/usr/bin/env bash
# Pestaña «Tarea»: la ficha de la tarea del agente, con sus criterios de aceptación como checklist.
#
# Contrato que fijan estas pruebas:
#   tarea.py    ficha(raiz, st_id) → (código, datos), solo lectura sobre el worktree del agente:
#               {tarea: {id, titulo, marca} | None  (su línea en tasks/TASKS.md),
#                ficha: {ruta, titulo, historia, criterios: [{texto, hecho}], terminada: [texto],
#                        markdown, recortado} | None}
#               La ficha es el .md de tasks/ (sin TASKS.md, README.md ni templates/) cuyo título
#               lleva <!-- st:<id> -->; si no hay, el .md de tasks/ que enlaza la línea de la tarea.
#               Nunca sale del worktree. Los comentarios <!-- --> no se muestran. Criterios: las
#               casillas de «Criterios de aceptación» / «Acceptance criteria» (si no hay esa
#               sección, todas las de la ficha). Id que no es hexadecimal → 400.
#               markdown como mucho FICHA_MAX caracteres (recortado=True si se cortó).
#   panel       api_tarea(datos, idioma) para POST /api/tarea {agente, op: ficha}: con la tarea del
#               estado del agente; un agente con instrucción libre → {libre: true, titulo,
#               instruccion} (del run/<agente>.prompt.txt).
#   html        sexta pestaña #ta-pestana y <aside id="tarea"> con #ta-t, #ta-criterios; claves ta_*
#               en los 5 idiomas; ta_mensaje_revisar con {ruta}
#   js          taMostrar se turna con las otras cinco; «Pedir revisión» envía
#               accion({proyecto:sel,texto:...ta_mensaje_revisar...})
#
#   tests/tarea-panel.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-tarea.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-ta-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/datos/run" "$T/wt/tasks/backlog" "$T/wt/tasks/templates" "$T/wt/tasks/in-progress"

cat > "$T/wt/tasks/TASKS.md" <<'MD'
# Tareas

- [ ] **Exportar a CSV** _(P1)_ <!-- st:a1b2c3d4e5f6 -->
- [~] **Enlace por ruta** — ver [ficha](in-progress/TASK-002-enlace.md) <!-- st:0000000000bb -->
- [ ] **Sin ficha** <!-- st:0000000000cc -->
- [ ] **Enlace que sale** [x](../../fuera.md) <!-- st:0000000000dd -->
MD
cat > "$T/wt/tasks/backlog/TASK-001-exportar.md" <<'MD'
# TASK-001 — Exportar a CSV <!-- st:a1b2c3d4e5f6 -->

## Historia de usuario

**Como** responsable de ventas
**Necesito** bajar los pedidos en CSV
**Para** cuadrarlos con contabilidad

## Criterios de aceptación

- [x] Botón «Exportar» en la lista de pedidos. <!-- st:111111111111 -->
- [ ] El CSV respeta los filtros activos. <!-- st:222222222222 -->
- [X] Las fechas van en ISO 8601.

## Reglas de negocio

- [ ] Esta casilla no es un criterio.

## La historia se considera terminada cuando

1. Contabilidad cuadra un mes completo con el CSV.
2. Está en producción.
MD
cat > "$T/wt/tasks/in-progress/TASK-002-enlace.md" <<'MD'
# TASK-002 — Enlace por ruta

## Acceptance criteria

- [ ] Primero
- [x] Segundo
MD
printf '# TASK-{NNN} <!-- st:a1b2c3d4e5f6 -->\n- [ ] plantilla\n' > "$T/wt/tasks/templates/plantilla.md"
printf '# Fuera <!-- st:0000000000dd -->\n- [ ] secreto\n' > "$T/fuera.md"
mkdir -p "$T/wt2/tasks"
{ echo '# Larga <!-- st:0000000000ee -->'; echo '- [ ] uno'; python3 -c 'print("x" * 200000)'; } > "$T/wt2/tasks/larga.md"

echo "{\"worktree\": \"$T/wt\", \"proyecto\": \"mi-app\", \"tarea\": \"a1b2c3d4e5f6\", \"titulo\": \"Exportar a CSV\"}" > "$T/datos/estado/mi-app.json"
echo "{\"worktree\": \"$T/wt\", \"proyecto\": \"mi-app\", \"tarea\": \"libre\", \"titulo\": \"Arreglar el login\"}" > "$T/datos/estado/libre-1.json"
printf 'Arreglar el login que falla con Safari.\n\nYa estás en la rama x.\n' > "$T/datos/run/libre-1.prompt.txt"
fallos=0

echo "1. tarea.py"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
try:
    import tarea
except ImportError:
    print("  FAIL falta el módulo tarea.py"); sys.exit(1)
T = os.environ["T"]
W = os.path.join(T, "wt")
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
c, d = tarea.ficha(W, "a1b2c3d4e5f6")
fi = d.get("ficha") or {}
debe("200 con la línea de TASKS.md", c == 200 and d.get("tarea") == {"id": "a1b2c3d4e5f6", "titulo": "Exportar a CSV", "marca": " "})
debe("encuentra la ficha por el st del título (no la plantilla)", fi.get("ruta") == "tasks/backlog/TASK-001-exportar.md")
debe("título sin el comentario", fi.get("titulo") == "TASK-001 — Exportar a CSV")
debe("historia de usuario", "Necesito" in fi.get("historia", "") and "cuadrarlos" in fi.get("historia", ""))
cr = fi.get("criterios") or []
debe("criterios de la sección, con su estado y sin comentarios", cr == [
    {"texto": "Botón «Exportar» en la lista de pedidos.", "hecho": True},
    {"texto": "El CSV respeta los filtros activos.", "hecho": False},
    {"texto": "Las fechas van en ISO 8601.", "hecho": True}])
debe("terminada cuando", fi.get("terminada") == ["Contabilidad cuadra un mes completo con el CSV.", "Está en producción."])
debe("markdown completo sin recortar", "Reglas de negocio" in fi.get("markdown", "") and fi.get("recortado") is False)
c, d = tarea.ficha(W, "0000000000bb")
fi = d.get("ficha") or {}
debe("ficha por el enlace de la línea", fi.get("ruta") == "tasks/in-progress/TASK-002-enlace.md" and d["tarea"]["marca"] == "~")
debe("criterios en inglés", [x["hecho"] for x in fi.get("criterios", [])] == [False, True])
c, d = tarea.ficha(W, "0000000000cc")
debe("sin ficha → ficha None con la línea", c == 200 and d.get("ficha") is None and d["tarea"]["titulo"] == "Sin ficha")
c, d = tarea.ficha(W, "0000000000dd")
debe("un enlace que sale del worktree no se lee", c == 200 and d.get("ficha") is None)
c, d = tarea.ficha(W, "ffffffffffff")
debe("id desconocido → sin tarea ni ficha", c == 200 and d.get("tarea") is None and d.get("ficha") is None)
debe("id inválido → 400", tarea.ficha(W, "../x")[0] == 400 and tarea.ficha(W, "")[0] == 400)
c, d = tarea.ficha(os.path.join(T, "wt2"), "0000000000ee")
fi = d.get("ficha") or {}
debe("ficha larga recortada a FICHA_MAX (sin TASKS.md)", c == 200 and d.get("tarea") is None and fi.get("recortado") is True
     and len(fi.get("markdown", "")) <= tarea.FICHA_MAX and fi.get("criterios") == [{"texto": "uno", "hecho": False}])
debe("sin carpeta tasks → 200 vacío", tarea.ficha(os.path.join(T, "casa"), "a1b2c3d4e5f6") == (200, {"tarea": None, "ficha": None}))
sys.exit(1 if f else 0)
PY

echo "2. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
api = getattr(panel, "api_tarea", lambda d, i: (0, {}))
c, r = api({"agente": "mi-app", "op": "ficha"}, "es")
debe("ficha de la tarea del agente", c == 200 and (r.get("ficha") or {}).get("ruta") == "tasks/backlog/TASK-001-exportar.md")
c, r = api({"agente": "libre-1", "op": "ficha"}, "es")
debe("instrucción libre", c == 200 and r.get("libre") is True and r.get("titulo") == "Arreglar el login" and "Safari" in r.get("instruccion", ""))
debe("agente desconocido → 404", api({"agente": "otro", "op": "ficha"}, "es")[0] == 404)
debe("op desconocida → 400", api({"agente": "mi-app", "op": "borrar"}, "es")[0] == 400)
CLAVES = ("ta_boton", "ta_pestana_aria", "ta_titulo", "ta_actualizar", "ta_plegar", "ta_ayuda", "ta_cargando", "ta_error",
          "ta_historia", "ta_criterios", "ta_progreso", "ta_terminada", "ta_sin_criterios", "ta_sin_ficha", "ta_sin_tarea",
          "ta_libre", "ta_ver_ficha", "ta_recortado", "ta_revisar", "ta_enviado", "ta_mensaje_revisar",
          "ta_marca_ ", "ta_marca_~", "ta_marca_r", "ta_marca_x")
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    p = h[h.index('<div class="pestanas">'):]; p = p[:p.index("</div>")]
    ok = ok and 'id="ta-pestana"' in p and 'aria-controls="tarea"' in p
    m = re.search(r'<aside id="tarea"[^>]*>(.*?)</aside>', h, re.S)
    ok = ok and bool(m) and all(f'id="{x}"' in m.group(1) for x in ("ta-t", "ta-criterios"))
    ok = ok and all(panel.CAT[i].get(k) for k in CLAVES) and "{ruta}" in panel.CAT[i].get("ta_mensaje_revisar", "")
    if not ok:
        print("         | falla en", i); break
debe("pestaña, panel y claves ta_* en los 5 idiomas", ok)
js = panel.JS.replace(" ", "")
def cuerpo(nombre):
    i = js.find("function" + nombre + "(")
    return js[i:js.find("\nfunction", i + 5)] if i >= 0 else ""
debe("taMostrar cierra las otras cinco", all(x in cuerpo("taMostrar") for x in ("shMostrar(false", "arMostrar(false", "cbMostrar(false", "prMostrar(false", "pbMostrar(false")))
debe("abrir cualquiera de las otras cierra Tarea", all("taMostrar(false" in cuerpo(n) for n in ("shMostrar", "arMostrar", "cbMostrar", "prMostrar", "pbMostrar")))
debe("habla con /api/tarea", "fetch('/api/tarea'" in js)
debe("«Pedir revisión» envía ta_mensaje_revisar al agente", "accion({proyecto:sel,texto:taT.ta_mensaje_revisar" in js)
sys.exit(1 if f else 0)
PY

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
