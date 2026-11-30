#!/usr/bin/env bash
# Panel de agentes estrecho: los filtros (Todos, Te necesitan, En pausa, Trabajando, Cerrados) y la fila de
# botones bajan a otra línea en vez de esconderse, y el selector de orden no se sale. Por inspección de panel.CSS
# (sin navegador ni tmux; el comportamiento real se verifica en el navegador).
#
#   tests/filtros-adaptables.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-filtros.XXXXXX")"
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

cat > "$T/aux/filtros.py" <<'PY'
import re, sys
import panel

CSS = panel.CSS


def regla(selector):
    """Declaraciones de la primera regla cuyo selector es exactamente `selector` (fuera de @media)."""
    for m in re.finditer(r"(^|[}\n])\s*([^{}@]+)\{([^{}]*)\}", CSS):
        if m.group(2).strip() == selector:
            return {k.strip(): v.strip() for k, v in
                    (d.split(":", 1) for d in m.group(3).split(";") if ":" in d)}
    raise AssertionError(f"no hay regla {selector}")


def caso_fila_se_parte(_):
    r = regla(".chips")
    assert r.get("display") == "flex", r
    assert r.get("flex-wrap") == "wrap", f".chips debe partir en varias líneas (flex-wrap:wrap), tiene {r.get('flex-wrap')!r}"
    assert r.get("overflow-x") in (None, "visible"), f".chips no debe esconder filtros con scroll horizontal ({r.get('overflow-x')!r})"


def caso_cada_filtro_entero(_):
    r = regla(".chip")
    assert r.get("white-space") == "nowrap", "el número y su nombre no se separan dentro de un filtro"


def caso_separacion_vertical(_):
    r = regla(".chips")
    gap = r.get("gap", "")
    assert gap and len(gap.split()) in (1, 2), f".chips necesita gap para separar las líneas, tiene {gap!r}"


def caso_selector_cabe(_):
    r = regla(".cr .ord select")
    assert r.get("width") == "100%", f"el selector de orden debe ocupar su hueco y no salirse ({r.get('width')!r})"
    assert r.get("min-width") == "0", "el selector de orden debe poder encogerse (min-width:0)"


def caso_botones_bajan(_):
    r = regla(".cr")
    assert r.get("flex-wrap") == "wrap", f"la fila de botones debe bajar de línea en vez de esconder ☰ ({r.get('flex-wrap')!r})"


def caso_config_y_menu_juntos(_):
    src = open(panel.__file__, encoding="utf-8").read()
    m = re.search(r'<span class="cr-g">(.*?)</span>\s*</div>', src, re.S)
    assert m, "Configuración y ☰ deben ir en un mismo grupo (<span class=\"cr-g\">) para bajar juntos"
    assert 'id="abrir-config"' in m.group(1) and 'id="densidad"' in m.group(1), m.group(1)[:200]
    assert 'id="abrir-nuevo"' not in m.group(1)
    r = regla(".cr-g")
    assert r.get("display") == "flex" and r.get("flex", "").startswith("0 0"), f".cr-g no se parte ni se encoge: {r}"


caso = globals()["caso_" + sys.argv[1]]
caso(sys.argv[1])
PY

debe "la fila de filtros baja a otra línea al estrechar el panel" "python3 '$T/aux/filtros.py' fila_se_parte"
debe "cada filtro queda entero (número y nombre juntos)"         "python3 '$T/aux/filtros.py' cada_filtro_entero"
debe "las líneas de filtros quedan separadas"                    "python3 '$T/aux/filtros.py' separacion_vertical"
debe "el selector de orden no se sale del panel"                 "python3 '$T/aux/filtros.py' selector_cabe"
debe "la fila de botones baja de línea en vez de esconder ☰"     "python3 '$T/aux/filtros.py' botones_bajan"
debe "Configuración y ☰ bajan juntos"                            "python3 '$T/aux/filtros.py' config_y_menu_juntos"

echo
echo "filtros-adaptables: $aciertos ok, $fallos fallos"
[ "$fallos" -eq 0 ]
