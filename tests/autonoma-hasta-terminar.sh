#!/usr/bin/env bash
# Autónoma = trabajar hasta terminar: Auto-continuar siempre activo en una sesión Autónoma, y
# reglas que piden llegar al PR dividiendo el trabajo con subagentes, skills y CLIs.
#
# Contrato que fijan estas pruebas:
#   auto.py   efectiva(conf, estado) → conf de auto_continuar con la que se decide: si la sesión
#             es Autónoma (estado.autonomia_sesion, o config.autonomia si no está), activo=True y
#             racha_max=MAX_RACHA_AUTONOMA (20..50); max y espera, los configurados. Si no, conf
#             tal cual (sin racha_max). decidir() respeta conf["racha_max"] (si falta, MAX_RACHA).
#             resumen() de un agente Autónomo con auto_continuar apagado no dice "off".
#   reglas    worker-prompt.autonoma(.en).md: sección para trabajar hasta terminar con
#             [[dixi:sigo]], un solo PR al final, subagentes para partes independientes, skills
#             del proyecto, CLIs o conectores, y worktree aislado para un subagente que edite
#   textos    autonomia_ayuda y auto_ayuda en los 5 idiomas lo cuentan (auto_ayuda con el tope)
#   docs      los manuales es/en lo explican
#
#   tests/autonoma-hasta-terminar.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-aut.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC AQUI T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-aut-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. auto.py"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys, time
sys.path.insert(0, os.environ["SRC"])
import auto, config
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
efectiva = getattr(auto, "efectiva", None)
debe("existe auto.efectiva", callable(efectiva))
if not callable(efectiva):
    sys.exit(1)
tope = getattr(auto, "MAX_RACHA_AUTONOMA", 0)
debe("MAX_RACHA_AUTONOMA entre 20 y 50 y mayor que MAX_RACHA", 20 <= tope <= 50 and tope > auto.MAX_RACHA)
apagado = {"activo": False, "max": 4, "espera": 30}
e = efectiva(apagado, {"autonomia_sesion": "autonoma", "config": {"autonomia": "equilibrada"}})
debe("sesión Autónoma: activo, con racha_max y su max/espera", e.get("activo") is True and e.get("racha_max") == tope
     and e.get("max") == 4 and e.get("espera") == 30)
debe("no cambia el dict original", apagado == {"activo": False, "max": 4, "espera": 30})
e = efectiva(apagado, {"config": {"autonomia": "autonoma"}})
debe("sin autonomia_sesion usa config.autonomia", e.get("activo") is True)
for est in ({"autonomia_sesion": "equilibrada", "config": {"autonomia": "autonoma"}}, {"autonomia_sesion": "supervisada"}, {}):
    if efectiva(apagado, est) != apagado:
        debe(f"no Autónoma queda igual: {est}", False); break
else:
    debe("sesión no Autónoma: conf tal cual", True)
caja = "──────────\n❯\xa0\n──────────\n  ? for shortcuts"
ahora = time.time()
estado = {"estado": "en_pausa", "config": {"motor": "claude"}, "fin_turno": {"ts": ahora - 5, "marca": "sigo"}, "actualizado": 1}
conf = {"activo": True, "max": 3, "espera": 45}
racha = auto.MAX_RACHA + 2
debe("fuera de Autónoma, la racha de MAX_RACHA para", auto.decidir(estado, conf, {"racha": racha}, caja, ahora, None, False) == ("nada", "tope"))
debe("en Autónoma sigue pasada esa racha", auto.decidir(estado, dict(conf, racha_max=tope), {"racha": racha}, caja, ahora, None, False)[0] == "programar")
debe("y para al llegar a racha_max", auto.decidir(estado, dict(conf, racha_max=tope), {"racha": tope}, caja, ahora, None, False) == ("nada", "tope"))
datos = os.environ["DIXI_TOWER_HOME"]
json.dump({"agente": "ag", "estado": "en_pausa", "autonomia_sesion": "autonoma",
           "config": {"motor": "claude", "autonomia": "autonoma", "auto_continuar": apagado}},
          open(os.path.join(datos, "estado", "ag.json"), "w"))
debe("resumen de un agente Autónomo no dice off", auto.resumen("ag").get("estado") != "off")
json.dump({"agente": "eq", "estado": "en_pausa", "autonomia_sesion": "equilibrada",
           "config": {"motor": "claude", "autonomia": "equilibrada", "auto_continuar": apagado}},
          open(os.path.join(datos, "estado", "eq.json"), "w"))
debe("resumen de uno Equilibrado apagado sigue en off", auto.resumen("eq").get("estado") == "off")
sys.exit(1 if f else 0)
PY

echo "2. Reglas de Autónoma"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
SRC = os.environ["SRC"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
es = open(os.path.join(SRC, "worker-prompt.autonoma.md"), encoding="utf-8").read().lower()
en = open(os.path.join(SRC, "worker-prompt.autonoma.en.md"), encoding="utf-8").read().lower()
debe("es: hasta terminar, con [[dixi:sigo]]", "hasta terminar" in es and "[[dixi:sigo]]" in es)
debe("es: un solo pull request al final", "un solo pull request" in es)
debe("es: subagentes, skills, cli/conectores y worktree aislado", all(x in es for x in ("subagente", "skill", "cli", "conector", "worktree aislado")))
debe("en: until done, with [[dixi:sigo]]", "until" in en and "done" in en and "[[dixi:sigo]]" in en)
debe("en: a single pull request", "a single pull request" in en)
debe("en: subagents, skills, cli/connectors and isolated worktree", all(x in en for x in ("subagent", "skill", "cli", "connector", "isolated worktree")))
sys.exit(1 if f else 0)
PY

echo "3. Textos"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys
SRC = os.environ["SRC"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
sys.path.insert(0, SRC)
import auto
tope = str(getattr(auto, "MAX_RACHA_AUTONOMA", "x"))
nombres = {"es": "auto-continuar", "en": "auto-continue", "pt": "continuar automaticamente", "fr": "continuation automatique", "de": "automatisch fortsetzen"}
ok = True
for i, n in nombres.items():
    t = json.load(open(os.path.join(SRC, "locales", f"{i}.json"), encoding="utf-8"))
    if n not in t["autonomia_ayuda"].lower() or tope not in t["auto_ayuda"]:
        print("         | falla en", i); ok = False
debe("autonomia_ayuda nombra Auto-continuar y auto_ayuda da el tope, en 5 idiomas", ok)
sys.exit(1 if f else 0)
PY

echo "4. Manuales"
for m in "$AQUI/docs/manual.es.md:hasta terminar" "$AQUI/docs/manual.md:until it is done"; do
  if grep -qi "${m#*:}" "${m%%:*}"; then echo "  ok   $(basename "${m%%:*}")"; else echo "  FAIL $(basename "${m%%:*}") no lo explica"; fallos=$((fallos + 1)); fi
done

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
