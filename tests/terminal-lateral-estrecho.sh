#!/usr/bin/env bash
# Panel lateral en pantalla estrecha, cola con el panel plegado y detalles de accesibilidad, por inspección de panel.JS/CSS
# (sin navegador ni tmux; el comportamiento real se verifica en el navegador).
#
#   tests/terminal-lateral-estrecho.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-lat-estr.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export T SRC PYTHONPATH="$SRC"
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos"
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
export LANG=en_US.UTF-8
fallos=0 aciertos=0
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 6 | cut -c1-220 | sed 's/^/         | /'; fi
  return 0
}
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos" "$T/aux"

cat > "$T/aux/estr.py" <<'PY'
import re, sys
import panel

JS, CSS = panel.JS, panel.CSS


def bloque(nombre):
    ini = JS.find(f"function {nombre}(")
    assert ini >= 0, f"no existe function {nombre}()"
    sig = JS.find("\n  function ", ini + 1)
    return JS[ini:sig if sig > 0 else len(JS)]


def caso_ficha_estrecho(_):
    c = bloque("shFicha")
    assert "mq.matches" in c, "shFicha no consulta mq.matches antes de restaurar"
    m = re.search(r"else if\(([^)]*(?:\([^)]*\))?[^)]*)\)\s*shMostrar\(true\)", c)
    assert m and "mq.matches" in m.group(1) and "!mq.matches" in m.group(1).replace(" ", ""), \
        "la restauración debe exigir !mq.matches"
    assert "shMostrar(true)" in c


def caso_cola_sin_reabrir(_):
    c = bloque("colaPaso")
    assert "shMostrar(true" not in c, "colaPaso no debe reabrir el panel"
    assert "shPestana()" in c, "colaPaso debe reflejar el progreso en la pestaña"
    assert "shPestana()" in bloque("colaFin"), "colaFin debe actualizar la pestaña"
    k = JS[JS.index("pEj.addEventListener('click'"):]
    k = k[:k.index("pCan.addEventListener")]
    assert "shMostrar(true" in k and k.index("shMostrar(true") < k.index("colaPaso("), \
        "lanzar la cola debe abrir el panel antes del primer paso"


def caso_css(_):
    assert not re.search(r"font:\s*13px/1\s+inherit", CSS.split(".sh-pestana{", 1)[1].split("}", 1)[0]), \
        "font:13px/1 inherit es invalido en .sh-pestana"
    r = CSS.split(".sh-pestana{", 1)[1].split("}", 1)[0]
    assert "font-size:13px" in r and "line-height:1" in r, "faltan font-size/line-height en .sh-pestana"
    css = re.sub(r"\s+", "", CSS)
    f = re.search(r"#sh-sep:focus-visible\{([^}]*)\}", css)
    assert f and ("opacity:1" in f.group(1) or "outline:2pxsolidvar(--azul)" in f.group(1)), \
        "#sh-sep:focus-visible sin contraste suficiente"


def caso_i18n(_):
    for i in ("es", "en"):
        for k in ("term_pestana_aria", "term_pestana_aria_vacia", "term_pestana_aria_cola"):
            assert panel.CAT[i].get(k), f"falta {k} en {i}"
        assert "{n}" not in panel.CAT[i]["term_pestana_aria_vacia"], "la variante vacia no lleva contador"


def caso_foco_primera(_):
    c = bloque("shAbrir")
    assert "sh-t" in c and "pideFoco=true" in c, "shAbrir no recupera el foco pendiente en la primera apertura"


def caso_muerto(_):
    j = JS[JS.index("shForm.addEventListener('submit'"):JS.index("bCer.addEventListener('click'")]
    assert "if(!shAbierto)shMostrar(true)" not in j, "codigo muerto en submit/click de shForm"


def caso_alt(_):
    k = JS[JS.index("ev.altKey||"):]
    k = k[:k.index("elegir(")]
    assert "mq.matches&&shAbierto" in k.replace(" ", ""), "Alt+flechas debe ignorarse con el modal estrecho abierto"


def caso_ficha_foco(_):
    c = bloque("shFicha")
    assert "shDevolverFoco()" in c, "shFicha debe devolver el foco al plegar sin worktree"


def caso_etiqueta(_):
    c = bloque("shPestana")
    assert "vacia" in c and "cola" in c, "shPestana debe elegir entre variantes sin contador y de cola"


globals()["caso_" + sys.argv[1]](sys.argv[2] if len(sys.argv) > 2 else None)
PY
caso() { (cd "$SRC" && python3 -B "$T/aux/estr.py" "$@"); }

debe "1. shFicha no restaura el panel con mq.matches (pantalla estrecha)" "caso ficha_estrecho"
debe "2. colaPaso no reabre el panel; el clic en ejecutar si, y la pestaña refleja la cola" "caso cola_sin_reabrir"
debe "3. CSS de la pestaña valido y foco visible del separador con contraste" "caso css"
debe "4. claves i18n nuevas en es/en" "caso i18n"
debe "5. primera apertura recupera el foco pendiente" "caso foco_primera"
debe "6. sin codigo muerto en submit/teclas de shForm" "caso muerto"
debe "7. Alt+flechas no cambia de agente con el modal estrecho" "caso alt"
debe "8. shFicha devuelve el foco al plegar sin worktree" "caso ficha_foco"
debe "9. aria-label de la pestaña con variantes vacia y de cola" "caso etiqueta"

echo
echo "$aciertos ok, $fallos con fallos"
[ "$fallos" -eq 0 ]
