#!/usr/bin/env bash
# Pestaña «PR y CI»: al integrar un PR desde el panel, el agente se entera solo.
#
# Contrato que fijan estas pruebas:
#   js        tras op:'integrar' el panel envía pr_aviso_agente con accion({proyecto, texto}) sin
#             esperar otro clic; si el envío sale bien muestra pr_integrado_avisado; si falla muestra
#             pr_integrado_sin_aviso y deja el botón «Avisar al agente» (.pr-avisar) para reintentar
#   accion    resuelve true si el panel aceptó el envío y false si no (antes no devolvía nada)
#   textos    pr_integrado_avisado y pr_integrado_sin_aviso en los 5 idiomas, con {numero}
#   docs      los manuales es/en dicen que el aviso sale solo
#
#   tests/pr-aviso-al-integrar.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-praviso.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC AQUI T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
unset DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    t = panel.CAT[i]
    ok = ok and all(t.get(k) and "{numero}" in t[k] for k in ("pr_integrado_avisado", "pr_integrado_sin_aviso"))
    if not ok:
        print("         | falla en", i); break
debe("pr_integrado_avisado y pr_integrado_sin_aviso en los 5 idiomas, con {numero}", ok)
debe("los textos nuevos no son copias del español", len({panel.CAT[i].get("pr_integrado_avisado") for i in ("es", "en", "fr", "de")}) == 4)
js = panel.JS.replace(" ", "")
i = js.find("op:'integrar',numero:")
tramo = js[i:i + 1400] if i >= 0 else ""
a, b = tramo.find("prT.pr_aviso_agente"), tramo.find("pr-avisar")
debe("tras integrar envía pr_aviso_agente con accion", a >= 0 and "accion({proyecto:" in tramo[max(0, a - 200):a + 200])
debe("el envío no espera al botón «Avisar al agente»", 0 <= a < b)
debe("si el envío sale bien muestra pr_integrado_avisado", "prT.pr_integrado_avisado" in tramo)
debe("si falla muestra pr_integrado_sin_aviso y deja el botón", "prT.pr_integrado_sin_aviso" in tramo and b >= 0)
j = js.find("functionaccion(datos){")
cuerpo = js[j:j + 600] if j >= 0 else ""
debe("accion resuelve true si el envío salió y false si no", "returntrue;" in cuerpo and "returnfalse;" in cuerpo)
sys.exit(1 if f else 0)
PY

echo "2. Manuales"
if grep -q "le avisa solo al agente" "$AQUI/docs/manual.es.md"; then echo "  ok   manual.es.md dice que el aviso sale solo"; else echo "  FAIL manual.es.md no dice que el aviso sale solo"; fallos=$((fallos + 1)); fi
if grep -q "tells the agent on its own" "$AQUI/docs/manual.md"; then echo "  ok   manual.md dice que el aviso sale solo"; else echo "  FAIL manual.md no dice que el aviso sale solo"; fallos=$((fallos + 1)); fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
