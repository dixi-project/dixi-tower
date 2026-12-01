#!/usr/bin/env bash
# Sugerencia del agente (texto atenuado en su caja `❯`) y tecla Tab.
#
# Caso real: con varias palabras, Claude Code pinta cada una en su propio bloque atenuado
# (`ESC[2m palabra ESC[0m` separados por espacios). La expresión solo aceptaba un bloque, así
# que esas sugerencias se perdían: la caja no las mostraba y Tab no las pegaba.
#
# Contrato:
#   panel.sugerencia(crudo)  une los bloques atenuados de la línea `❯`; "" si no hay sugerencia,
#                            si hay texto no atenuado (lo que escribiste) o si es el consejo «Try …»
#   tecla Tab                está en panel.TECLAS y hay un botón data-tecla="Tab" en los 5 idiomas
#
#   tests/sugerencia.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-sugerencia.XXXXXX")"
export SRC PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-sug-$$" DIXI_TOWER_NOTIFY=0
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
python3 -B - <<'PY'
import os, sys
sys.path.insert(0, os.environ["SRC"])
import panel

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

E = "\x1b"
def caja(linea):
    # La caja de Claude Code: la línea ❯, el separador y la barra de estado.
    return "\n".join(["texto anterior", E + "[38;5;244m" + "─" * 40, linea, E + "[38;5;244m" + "─" * 40,
                      E + "[39m  " + E + "[1m" + E + "[36mPROYECTO" + E + "[0m"])
s = panel.sugerencia
debe("un solo bloque atenuado", s(caja(E + "[39m❯\xa0" + E + "[2mque sigue" + E + "[0m")) == "que sigue")
debe("varias palabras, cada una en su bloque (el caso que fallaba)",
     s(caja(E + "[39m❯\xa0" + E + "[2mya" + E + "[0m " + E + "[2minicié" + E + "[0m " + E + "[2msesión," + E + "[0m "
            + E + "[2mrevisa" + E + "[0m")) == "ya inicié sesión, revisa")
debe("muchas palabras",
     s(caja(E + "[39m❯\xa0" + " ".join(E + "[2m" + w + E + "[0m" for w in "dame el texto para el anuncio con la actualización".split())))
     == "dame el texto para el anuncio con la actualización")
debe("caja vacía con color de prompt: sin sugerencia", s(caja(E + "[38;5;246m❯\xa0" + E + "[39m")) == "")
debe("solo ❯: sin sugerencia", s(caja(E + "[39m❯")) == "")
debe("lo que escribiste (sin atenuar) no es sugerencia", s(caja(E + "[39m❯\xa0hola mundo")) == "")
debe("mezcla de atenuado y escrito: no es sugerencia",
     s(caja(E + "[39m❯\xa0" + E + "[2mabc" + E + "[0m xyz")) == "")
debe("el consejo «Try …» no cuenta", s(caja(E + "[39m❯\xa0" + E + "[2mTry \"fix lint errors\"" + E + "[0m")) == "")
debe("se limita a 500 caracteres", len(s(caja(E + "[39m❯\xa0" + E + "[2m" + "x" * 900 + E + "[0m"))) == 500)

debe("Tab está entre las teclas permitidas", "Tab" in panel.TECLAS)
debe("botón Tab en los 5 idiomas", all('data-tecla="Tab"' in panel.pagina(i) for i in ("es", "en", "pt", "fr", "de")))
sys.exit(1 if fallos else 0)
PY
r=$?
echo; [ "$r" = 0 ] && echo "Todo pasó." || echo "Hubo fallos."; exit $r
