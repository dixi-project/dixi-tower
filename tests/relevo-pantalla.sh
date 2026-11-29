#!/usr/bin/env bash
# El relevo no se escribe sobre una pantalla ocupada (borrador, menú, caja de permiso) y
# solo retiene a auto-continuar cuando está listo para entregarse.
#   tests/relevo-pantalla.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
TM_DIR="$(mktemp -d /tmp/dtrp.XXXXXX)"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-relevo-pan.XXXXXX")"
SES="relpan-$$"
export TMUX_TMPDIR="$TM_DIR" SHELL=/bin/bash DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="$SES" SRC
unset TMUX TMUX_PANE DIXI_AGENTES_HOME DIXI_AGENTES_SESION
limpiar() { tmux kill-server 2>/dev/null; rm -rf "$TM_DIR" "$T"; }
trap limpiar EXIT

mkdir -p "$DIXI_TOWER_HOME/estado" "$DIXI_TOWER_HOME/worktrees/ag"
# La ventana «ag-otro» existe primero: tmux resolvería «ag» por prefijo hacia ella.
tmux new-session -d -s "$SES" -x 200 -y 50 -n ag-otro -- env PS1='$ ' bash --norc --noprofile
tmux new-window -d -t "=$SES:" -n ag -- env PS1='$ ' bash --norc --noprofile
sleep 0.5

python3 -B - <<'PY'
import json, os, signal, sys, time, traceback
signal.alarm(120)
sys.path.insert(0, os.environ["SRC"])
import auto, config, relevo, shell
import panel

SES = os.environ["DIXI_TOWER_SESSION"]
HOME = os.environ["DIXI_TOWER_HOME"]
fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

def caso(nombre):
    def deco(f):
        print(nombre)
        try:
            f()
        except Exception:
            global fallos
            fallos += 1
            print("  FAIL excepción:\n" + traceback.format_exc())
    return deco

os.makedirs(os.path.join(HOME, "estado"), exist_ok=True)
with open(config.ruta_estado("ag"), "w") as fh:
    json.dump({"worktree": os.path.join(HOME, "worktrees", "ag"), "idioma": "es", "estado": "en_pausa"}, fh)
wid_ag = shell.ventana_agente(SES, "ag")
envios = []
auto.enviar_texto = lambda wid, texto: (envios.append((wid, texto)), True)[1]

def con_pantalla(p):
    auto._capturar = lambda wid: p
    envios.clear()
    relevo._pendientes.clear()
    relevo.registrar("ag", wid_ag, "echo x", None, "es")
    return panel.escribir_relevo("ag", "relevo")

@caso("C1. no se escribe sobre una pantalla ocupada")
def _():
    r = con_pantalla("hecho\n❯ borrador a medias\n")
    debe("caja con borrador: no se envía", r is False and envios == [])
    debe("y el relevo sigue pendiente", relevo.pendiente("ag"))
    r = con_pantalla("Do you want to proceed?\n❯ 1. Yes\n  2. No\n")
    debe("caja de permiso: no se envía", r is False and envios == [])
    r = con_pantalla("hecho\n❯ \n")
    debe("caja vacía: se entrega a la ventana del agente", r is True and len(envios) == 1 and envios[0][0] == wid_ag)
    relevo._pendientes.clear()

@caso("C2. auto-continuar solo se retiene con el relevo listo")
def _():
    relevo._pendientes.clear()
    debe("el panel no enlaza retener a pendiente", auto.retener is not relevo.pendiente)
    relevo.registrar("ag", wid_ag, "npm run dev", 0, "es")
    debe("comando sin terminar: no retiene", auto.retener("ag") is False)
    relevo._pendientes["ag"]["items"][0]["salida"] = []
    relevo._pendientes["ag"]["libre_desde"] = time.time()
    debe("salidas cerradas y terminal quieta: retiene", auto.retener("ag") is True)
    debe("agente sin relevo: no retiene", auto.retener("otro") is False)
    relevo._pendientes.clear()

print("\nTodo pasó." if not fallos else f"\n{fallos} fallos.")
sys.exit(1 if fallos else 0)
PY
