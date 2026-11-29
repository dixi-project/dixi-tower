#!/usr/bin/env bash
# Restauración del panel lateral abierto y foco al abrirlo, por inspección de panel.JS
# (sin navegador ni tmux; el comportamiento real se verifica en el navegador).
#
#   tests/terminal-lateral-restauracion.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-lat-rest.XXXXXX")"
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

cat > "$T/aux/rest.py" <<'PY'
import sys
import panel

JS = panel.JS


def bloque(nombre):
    ini = JS.find(f"function {nombre}(")
    assert ini >= 0, f"no existe function {nombre}()"
    sig = JS.find("\n  function ", ini + 1)
    return JS[ini:sig if sig > 0 else len(JS)]


def caso_ficha(_):
    c = bloque("shFicha")
    assert "shMostrar(true)" in c, "shFicha no restaura el panel abierto"
    assert "shPref()" in c, "shFicha no consulta la preferencia guardada al evaluar"
    assert "abrir" not in c and "shAbrir" not in c and "shPeticion" not in c, "la restauración no debe hacer POST"
    p = bloque("shPref")
    assert "localStorage.getItem('torre.sh.abierto')" in p, "shPref no relee localStorage"


def caso_sin_post(_):
    c = bloque("shMostrar")
    assert "shAbrir" not in c and "shOp(" not in c and "shPeticion" not in c, "shMostrar no debe hacer POST"
    assert "shTick()" in c, "shMostrar debe cargar GET /shell/ al abrir"


def caso_foco(_):
    m = bloque("shMostrar")
    assert m.index("shSec.hidden=!si") < m.index("shFoco()"), "se enfoca antes de quitar hidden"
    assert "pideFoco=true" in m, "shMostrar no marca el foco pendiente"
    f = bloque("shFoco")
    assert "$('sh-t')" in f and "shInput" in f, "shFoco debe elegir entre #sh-input y #sh-t"
    t = bloque("shTick")
    assert "pideFoco" in t, "shTick no reaplica el foco tras conocer si la terminal está abierta"
    assert t.index("pideFoco") < t.index("par[0]===shUltimo"), "el foco se reaplica después del return por HTML repetido"
    assert t.index("shForm.hidden=!par[1]") < t.index("shFoco()"), "se enfoca antes de actualizar la caja"


globals()["caso_" + sys.argv[1]](sys.argv[2] if len(sys.argv) > 2 else None)
PY
caso() { (cd "$SRC" && python3 -B "$T/aux/rest.py" "$@"); }

debe "1. shFicha restaura tras cargar la ficha, releyendo la preferencia, sin POST" "caso ficha"
debe "2. shMostrar no hace POST y pide GET /shell/ al abrir" "caso sin_post"
debe "3. foco: tras quitar hidden y de nuevo al cargar el estado de la terminal" "caso foco"

echo
echo "$aciertos ok, $fallos con fallos"
[ "$fallos" -eq 0 ]
