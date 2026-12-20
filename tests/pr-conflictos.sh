#!/usr/bin/env bash
# Pestaña «PR y CI»: botón «Resolver con el agente» en un PR abierto con conflictos.
#
# El panel no toca el código: le envía al agente de la pestaña la instrucción de fusionar la rama
# base en la rama del PR, resolver los conflictos sin perder cambios de ningún lado, correr las
# pruebas y empujar sin forzar.
#
# Contrato que fijan estas pruebas:
#   catálogo  pr_resolver, pr_resolver_ayuda y pr_mensaje_conflictos en los 5 idiomas;
#             pr_mensaje_conflictos con {numero}, {rama} y {base}, y nombra `git merge` y
#             `--force` (para prohibirlo).
#   js        botón .pr-resolver solo con el PR abierto y con conflictos; manda con
#             accion({proyecto, texto}) el mensaje pr_mensaje_conflictos relleno.
#   docs      docs/manual.es.md y docs/manual.md explican «Resolver con el agente».
#
#   tests/pr-conflictos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-prc.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC AQUI T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-prc-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
for i in panel.IDIOMAS:
    cat = panel.CAT[i]
    debe("claves en " + i, all(cat.get(k) for k in ("pr_resolver", "pr_resolver_ayuda", "pr_mensaje_conflictos")))
    m = cat.get("pr_mensaje_conflictos", "")
    debe("mensaje con {numero}, {rama} y {base} en " + i, all(x in m for x in ("{numero}", "{rama}", "{base}")))
    debe("mensaje con git merge y sin forzar en " + i, "git merge" in m and "--force" in m)
js = panel.JS.replace(" ", "")
debe("js crea .pr-resolver", "pr-resolver" in js)
debe("solo con PR abierto y conflictos", re.search(r"p\.estado==='OPEN'&&p\.conflictos", js) is not None)
debe("envía pr_mensaje_conflictos al agente", "prT.pr_mensaje_conflictos" in js and "accion({proyecto:" in js)
sys.exit(1 if f else 0)
PY

echo "2. Manuales"
for m in manual.es manual; do
  if grep -q 'Resolver con el agente\|Resolve with agent' "$AQUI/docs/$m.md"; then
    echo "  ok   $m explica el botón de conflictos"
  else
    echo "  FAIL $m explica el botón de conflictos"; fallos=$((fallos + 1))
  fi
done

if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "$fallos bloque(s) fallaron."; exit 1; fi
