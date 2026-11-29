#!/usr/bin/env bash
# Pruebas de «Nuevo agente › Proyecto»: los proyectos con agentes abiertos van
# primero, en su propio grupo, con el número de agentes abiertos.
#
# Todo ocurre en una carpeta temporal: HOME, datos, proyectos (repos git falsos
# alfa, beta, gama y delta), una sesión tmux propia con ventanas `sleep 600` (en un
# socket tmux propio, TMUX_TMPDIR) y un panel propio en un puerto libre. No toca los
# agentes ni el tmux de quien la ejecuta. Cada comprobador de Python se corta solo
# a los 40 s (signal.alarm); el panel y el tmux se matan en el `trap`.
#
# Contrato que fijan estas pruebas (HTML de opciones_proyecto(idioma) y de GET /<idioma>/carpetas):
#   «Abierto»   agente con estado/<agente>.json legible, `proyecto` entre carpetas() y
#               ventana tmux llamada <agente> viva. Detenido (sin ventana), ventana
#               `~agente`, JSON corrupto y proyecto fuera de carpetas() no cuentan.
#   sin abiertos  EXACTAMENTE: <option value="">{elige_proyecto}</option> + una
#               <option value="{n}">{n}</option> por proyecto, en el orden de carpetas(); sin <optgroup>.
#   con abiertos  <option value="">…</option>
#               <optgroup label="{n_grupo_abiertos}"><option value="{n}">{n} — {n_abiertos}</option>…</optgroup>
#               y, solo si queda algún proyecto, <optgroup label="{n_grupo_otros}"><option value="{n}">{n}</option>…</optgroup>
#               (orden de carpetas() dentro de cada grupo; sin espacios entre etiquetas; `value` = solo el nombre).
#   textos      es: «Con agentes abiertos» · «Otros proyectos» · «{n} abierto» (1) · «{n} abiertos»
#               en: «With open agents» · «Other projects» · «{n} open» (1 y N)
#               opción abierta = «{nombre} — {n_abiertos}» (raya larga U+2014 entre espacios)
#   claves i18n n_grupo_abiertos, n_grupo_otros, n_abiertos_uno, n_abiertos_varios,
#               n_opcion_abiertos («{nombre} — {n}»), n_proyecto_ayuda (en es.json y en.json)
#   ayuda       el <label id="n-lbl-proyecto"> de pagina(idioma) contiene <span>{n_proyecto_ayuda}</span>
#   rendimiento una sola llamada a tmux; sin ligero(), estado_codex(), modelo_de() ni espera_al_arrancar()
#   lanzar      «alfa — 2 abiertos» no es un proyecto (400, p_proyecto_invalido); «alfa» pasa la validación
#
#   tests/proyectos-abiertos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-abiertos.XXXXXX")"
T="$(cd "$T" && pwd -P)"
# El socket de tmux va en una ruta corta (el límite de un socket unix es ~104 caracteres).
TM="$(mktemp -d /tmp/dtab.XXXXXX)"
S="dixi-tower-abiertos-$$"
export T SRC S PYTHONPATH="$SRC" TMUX_TMPDIR="$TM"
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" DIXI_TOWER_SESSION="$S"
export DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset TMUX DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_AGENTES_SESION DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
fallos=0 aciertos=0 PANEL_PID=""
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 5 | cut -c1-260 | sed 's/^/         | /'; fi
  return 0
}
limpieza() {
  [ -n "$PANEL_PID" ] && kill "$PANEL_PID" 2>/dev/null
  tmux kill-session -t "=$S" 2>/dev/null
  tmux kill-server 2>/dev/null          # solo el servidor del socket propio (TMUX_TMPDIR)
  rm -rf "$T" "$TM"
}
trap limpieza EXIT
trap 'exit 130' INT TERM

mkdir -p "$T/casa" "$T/datos/estado" "$T/aux"
for r in alfa beta gama delta; do
  mkdir -p "$T/proyectos/$r"
  git -C "$T/proyectos/$r" init -q 2>/dev/null || mkdir -p "$T/proyectos/$r/.git"
done
mkdir -p "$T/proyectos/sin-git"   # no es un repo: nunca debe salir

# Estados y ventanas. estado AGENTE PROYECTO; ventana NOMBRE; reiniciar.
estado()  { printf '{"proyecto": "%s", "estado": "en_pausa", "actualizado": 1}' "$2" > "$DIXI_TOWER_HOME/estado/$1.json"; }
ventana() { tmux new-window -d -t "=$S:" -n "$1" 'sleep 600'; }
reiniciar() {
  rm -f "$DIXI_TOWER_HOME"/estado/*.json
  tmux list-windows -t "=$S" -F '#W' 2>/dev/null | while IFS= read -r w; do
    [ "$w" = "_guardia" ] || tmux kill-window -t "=$S:$w" 2>/dev/null
  done
  return 0
}

# Comprobador común: esq.py IDIOMA 'JSON' [panel|http:PUERTO]
#   JSON = {"abiertos": [["alfa", 2], ["beta", 1]], "otros": ["delta", "gama"]}
cat > "$T/aux/esq.py" <<'PY'
import html, http.client, json, signal, sys
signal.alarm(40)
import panel
idioma, esp = sys.argv[1], json.loads(sys.argv[2])
fuente = sys.argv[3] if len(sys.argv) > 3 else "panel"
t = panel.CAT[idioma]
for k in ("n_grupo_abiertos", "n_grupo_otros", "n_abiertos_uno", "n_abiertos_varios"):
    assert esp["abiertos"] == [] or k in t, f"falta la clave {k} en el catálogo {idioma}"
e = lambda s: html.escape(s, quote=True)
def op(v, txt): return f'<option value="{e(v)}">{e(txt)}</option>'
def uno(n): return t["n_abiertos_uno" if n == 1 else "n_abiertos_varios"].replace("{n}", str(n))
esperado = op("", t["elige_proyecto"])
if esp["abiertos"]:
    esperado += f'<optgroup label="{e(t["n_grupo_abiertos"])}">'
    esperado += "".join(op(n, f"{n} — {uno(k)}") for n, k in esp["abiertos"]) + "</optgroup>"
    if esp["otros"]:
        esperado += f'<optgroup label="{e(t["n_grupo_otros"])}">' + "".join(op(n, n) for n in esp["otros"]) + "</optgroup>"
else:
    esperado += "".join(op(n, n) for n in esp["otros"])
if fuente == "panel":
    real = panel.opciones_proyecto(idioma)
else:
    c = http.client.HTTPConnection("127.0.0.1", int(fuente.split(":")[1]), timeout=8)
    c.request("GET", f"/{idioma}/carpetas")
    r = c.getresponse()
    assert r.status == 200, f"GET /{idioma}/carpetas -> {r.status}"
    real = r.read().decode()
assert real == esperado, f"\n  real:     {real}\n  esperado: {esperado}"
PY
py()  { (cd "$SRC" && python3 -B "$@"); }
esq() { py "$T/aux/esq.py" "$@"; }
OTROS4='["alfa","beta","delta","gama"]'

echo "1. Sin agentes: el HTML de siempre"
debe "sin sesión tmux ni estados: sin <optgroup> y values en el orden de carpetas() (es)" \
  "esq es '{\"abiertos\": [], \"otros\": $OTROS4}'"
debe "sin sesión tmux ni estados: igual en en" \
  "esq en '{\"abiertos\": [], \"otros\": $OTROS4}'"

tmux new-session -d -s "$S" -n _guardia 'sleep 600' || { echo "no se pudo crear la sesión tmux de prueba"; exit 1; }

echo "2. Grupo de abiertos con contador (es)"
reiniciar
estado alfa alfa; estado alfa@2 alfa; estado beta beta; estado gama gama   # gama: sin ventana (detenido)
ventana alfa; ventana alfa@2; ventana beta
debe "alfa — 2 abiertos, beta — 1 abierto; luego delta y gama sin sufijo; value=\"alfa\" exacto" \
  "esq es '{\"abiertos\": [[\"alfa\",2],[\"beta\",1]], \"otros\": [\"delta\",\"gama\"]}'"
debe "el placeholder va primero, fuera de los grupos, y ningún proyecto se repite" \
  "py - <<'PY'
import panel, re
h = panel.opciones_proyecto('es')
assert h.startswith('<option value=\"\">'), h[:80]
assert h.index('<option value=\"\">') < h.index('<optgroup'), 'el placeholder debe ir antes de los grupos'
vals = re.findall(r'<option value=\"([^\"]*)\"', h)
assert vals == ['', 'alfa', 'beta', 'delta', 'gama'], vals
assert h.count('<optgroup') == 2 and 'value=\"alfa\"' in h and 'sin-git' not in h
PY"

echo "3. Lo mismo en inglés"
debe "alfa — 2 open, beta — 1 open; With open agents / Other projects" \
  "esq en '{\"abiertos\": [[\"alfa\",2],[\"beta\",1]], \"otros\": [\"delta\",\"gama\"]}'"
debe "textos literales fijados (es y en)" \
  "py - <<'PY'
import panel
for i, g, o, uno, var in (('es', 'Con agentes abiertos', 'Otros proyectos', 'alfa — 1 abierto', 'alfa — 2 abiertos'),
                          ('en', 'With open agents', 'Other projects', 'alfa — 1 open', 'alfa — 2 open')):
    t = panel.CAT[i]
    assert t['n_grupo_abiertos'] == g and t['n_grupo_otros'] == o, (i, t.get('n_grupo_abiertos'), t.get('n_grupo_otros'))
    n = lambda k: t['n_opcion_abiertos'].replace('{nombre}', 'alfa').replace('{n}', t[k].replace('{n}', '%d' % (1 if k.endswith('uno') else 2)))
    assert n('n_abiertos_uno') == uno and n('n_abiertos_varios') == var, (i, n('n_abiertos_uno'), n('n_abiertos_varios'))
PY"

echo "4. Detenidos y ventanas ~agente no cuentan"
reiniciar
estado alfa alfa; ventana '~alfa'
debe "ventana ~alfa viva y estado alfa sin ventana: alfa no está abierto (sin grupos)" \
  "esq es '{\"abiertos\": [], \"otros\": $OTROS4}'"

echo "5. JSON corrupto"
reiniciar
estado beta beta; ventana beta
printf '{no es json' > "$DIXI_TOWER_HOME/estado/roto.json"; ventana roto
debe "estado/roto.json corrupto (con ventana): no falla ni cuenta; beta sigue abierto" \
  "esq es '{\"abiertos\": [[\"beta\",1]], \"otros\": [\"alfa\",\"delta\",\"gama\"]}'"

echo "6. Proyecto fuera de carpetas()"
reiniciar
estado ext externo; ventana ext; estado gama gama; ventana gama
debe "estado vivo de «externo»: no aparece ni cuenta; gama sí" \
  "esq es '{\"abiertos\": [[\"gama\",1]], \"otros\": [\"alfa\",\"beta\",\"delta\"]}'"

echo "7. Todos abiertos"
reiniciar
for r in alfa beta gama delta; do estado "$r" "$r"; ventana "$r"; done
debe "sin grupo «Otros proyectos» vacío (en)" \
  "esq en '{\"abiertos\": [[\"alfa\",1],[\"beta\",1],[\"delta\",1],[\"gama\",1]], \"otros\": []}'"
debe "escapado del HTML en label y textos" \
  "py - <<'PY'
import panel
h = panel.opciones_proyecto('es')
assert '<optgroup label=\"Con agentes abiertos\">' in h and 'Otros proyectos' not in h, h
PY"

echo "8. HTTP con panel propio"
reiniciar
estado alfa alfa; estado alfa@2 alfa; estado beta beta; ventana alfa; ventana alfa@2; ventana beta
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
python3 -B "$SRC/panel.py" "$P" >"$T/panel.log" 2>&1 &
PANEL_PID=$!
for _ in $(seq 1 40); do curl -s -m 1 "http://127.0.0.1:$P/es/lista" >/dev/null 2>&1 && break; sleep 0.25; done
curl -s -m 2 "http://127.0.0.1:$P/es/lista" >/dev/null 2>&1 || echo "  (el panel de prueba no arrancó: $(tail -n 2 "$T/panel.log" | tr '\n' ' '))"
debe "GET /es/carpetas: 200 con los grupos en español" \
  "esq es '{\"abiertos\": [[\"alfa\",2],[\"beta\",1]], \"otros\": [\"delta\",\"gama\"]}' http:$P"
debe "GET /en/carpetas: 200 con los grupos en inglés" \
  "esq en '{\"abiertos\": [[\"alfa\",2],[\"beta\",1]], \"otros\": [\"delta\",\"gama\"]}' http:$P"
debe "tras cerrar una ventana, /es/carpetas se recalcula en la siguiente petición" \
  "tmux kill-window -t '=$S:alfa@2' && esq es '{\"abiertos\": [[\"alfa\",1],[\"beta\",1]], \"otros\": [\"delta\",\"gama\"]}' http:$P"

echo "9. Coste: una sola llamada a tmux"
reiniciar
estado alfa alfa; estado alfa@2 alfa; estado beta beta; ventana alfa; ventana alfa@2; ventana beta
cat > "$T/aux/coste.py" <<'PY'
import signal
signal.alarm(40)
import panel
llamadas = {"tmux": 0, "vivas": 0}
def prohibida(nombre):
    def f(*a, **k): raise AssertionError(f"opciones_proyecto no debe llamar a {nombre}()")
    return f
vivas0, sh0 = panel.ventanas_vivas, panel.sh
def vivas():
    llamadas["vivas"] += 1
    return vivas0()
def sh(*a, **k):
    if a and a[0] == "tmux": llamadas["tmux"] += 1
    return sh0(*a, **k)
panel.ventanas_vivas, panel.sh = vivas, sh
for n in ("ligero", "estado_codex", "modelo_de", "espera_al_arrancar"):
    setattr(panel, n, prohibida(n))
h = panel.opciones_proyecto("es")
assert "<optgroup" in h, "sin grupos: " + h
assert llamadas["vivas"] == 1, f"ventanas_vivas() se llamó {llamadas['vivas']} veces"
assert llamadas["tmux"] == 1, f"se llamó a tmux {llamadas['tmux']} veces"
PY
debe "ventanas_vivas() y tmux una vez; ligero/estado_codex/modelo_de/espera_al_arrancar ninguna" 'py "$T/aux/coste.py"'

echo "10. Ayuda y catálogos"
cat > "$T/aux/ayuda.py" <<'PY'
import json, os, re, signal, html
signal.alarm(40)
import panel
CLAVES = ("n_grupo_abiertos", "n_grupo_otros", "n_abiertos_uno", "n_abiertos_varios", "n_opcion_abiertos", "n_proyecto_ayuda")
for i in ("es", "en"):
    cat = json.load(open(os.path.join(os.environ["SRC"], "locales", i + ".json"), encoding="utf-8"))
    for k in CLAVES:
        assert isinstance(cat.get(k), str) and cat[k].strip(), f"falta {k} en {i}.json"
    assert "{n}" in cat["n_abiertos_uno"] and "{n}" in cat["n_abiertos_varios"], i
    assert "{nombre}" in cat["n_opcion_abiertos"] and "{n}" in cat["n_opcion_abiertos"], i
    pag = panel.pagina(i)
    m = re.search(r'<label id="n-lbl-proyecto"[^>]*>(.*?)</label>', pag, re.S)
    assert m, f"[{i}] no hay #n-lbl-proyecto"
    esp = "<span>" + html.escape(cat["n_proyecto_ayuda"]) + "</span>"
    assert esp in m.group(1), f"[{i}] falta la ayuda dentro del label: {esp[:80]}"
    assert m.group(1).index("<select") < m.group(1).index(esp), f"[{i}] la ayuda va tras el <select>"
assert json.load(open(os.path.join(os.environ["SRC"], "locales", "es.json"), encoding="utf-8"))["n_proyecto_ayuda"].startswith("Puedes abrir varios agentes en el mismo proyecto")
PY
debe "6 claves en es.json y en.json; pagina(es|en) con la ayuda dentro de #n-lbl-proyecto" 'py "$T/aux/ayuda.py"'

echo "11. lanzar() valida contra carpetas()"
cat > "$T/aux/lanzar.py" <<'PY'
import signal
signal.alarm(40)
import panel
from mensajes import t as tr
base = {"tarea": "libre", "instruccion": "", "_idioma": "es"}   # sin instrucción: corta tras validar, no ejecuta agentes.sh
cod, msg = panel.lanzar(dict(base, proyecto="alfa — 2 abiertos"))
assert (cod, msg) == (400, tr("p_proyecto_invalido", "es")), (cod, msg)
cod, msg = panel.lanzar(dict(base, proyecto="alfa"))
assert msg != tr("p_proyecto_invalido", "es"), "«alfa» debe pasar la validación del proyecto"
assert msg == tr("falta_instruccion", "es"), (cod, msg)
PY
debe "«alfa — 2 abiertos» da 400 p_proyecto_invalido; «alfa» pasa la validación" 'py "$T/aux/lanzar.py"'

echo
echo "$aciertos pasaron, $fallos fallaron"
[ "$fallos" -eq 0 ]
