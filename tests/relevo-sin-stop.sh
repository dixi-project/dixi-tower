#!/usr/bin/env bash
# El relevo de «Tu terminal» llega aunque el agente no pase por `Stop`.
#
# Contrato que fijan estas pruebas:
#   estado-hook  SessionStart con source=compact (compactación en reposo) no toca el estado si
#                el agente estaba en_pausa o te_necesita (ni reescribe el archivo); con el agente
#                trabajando, o con otro source, sigue como antes (trabajando)
#   panel        estado_para_relevo(agente): si el hook dice «trabajando» pero un agente Claude
#                lleva RELEVO_QUIETA (≥ 60 s) con la pantalla quieta, sin «esc to interrupt» ni
#                menús y con la caja vacía (un turno cortado por un error de la API no dispara
#                Stop), cuenta como en_pausa. Con la pantalla cambiando o ocupada, no
#   shell        existe(wid): False solo si tmux responde y la ventana no está; ante un fallo de
#                tmux, True
#   relevo       tick(): si la terminal registrada ya no existe, cierra sus comandos sin salida
#                y entrega el relevo en vez de esperar 24 h
#
#   tests/relevo-sin-stop.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-rss.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-rss-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0

echo "1. estado-hook y la compactación"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, subprocess, sys
SRC, T = os.environ["SRC"], os.environ["T"]
ruta = os.path.join(T, "datos", "estado", "ag.json")
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def hook(ev, previo):
    json.dump(previo, open(ruta, "w"))
    antes = open(ruta).read()
    env = dict(os.environ, DIXI_AGENTE_PROYECTO="ag", DIXI_TOWER_NOTIFY="0")
    subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "estado-hook.py")], input=json.dumps(ev),
                   capture_output=True, text=True, env=env)
    return json.load(open(ruta)), open(ruta).read() == antes
compacta = {"hook_event_name": "SessionStart", "source": "compact", "session_id": "s1", "cwd": T}
d, igual = hook(compacta, {"agente": "ag", "estado": "en_pausa", "actualizado": 1})
debe("compactación en pausa: sigue en_pausa y no reescribe", d["estado"] == "en_pausa" and igual)
d, igual = hook(compacta, {"agente": "ag", "estado": "te_necesita", "actualizado": 1})
debe("compactación esperando a la persona: sigue te_necesita", d["estado"] == "te_necesita" and igual)
d, _ = hook(compacta, {"agente": "ag", "estado": "trabajando", "actualizado": 1})
debe("compactación a mitad de turno: sigue trabajando", d["estado"] == "trabajando")
for source in ("startup", "resume", "clear"):
    d, _ = hook(dict(compacta, source=source), {"agente": "ag", "estado": "en_pausa", "actualizado": 1})
    if d["estado"] != "trabajando":
        debe(f"SessionStart {source} → trabajando", False); break
else:
    debe("otros SessionStart siguen poniendo trabajando", True)
sys.exit(1 if f else 0)
PY

echo "2. shell.existe y relevo con la terminal cerrada"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, subprocess, sys
sys.path.insert(0, os.environ["SRC"])
import shell, relevo
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
existe = getattr(shell, "existe", None)
debe("existe shell.existe", callable(existe))
if not callable(existe):
    sys.exit(1)
real = shell._tmux
shell._tmux = lambda *a: subprocess.CompletedProcess(a, 0, "@1\n@7\n", "")
debe("ventana listada → True", existe("@7") is True)
debe("ventana que ya no está → False", existe("@9") is False)
shell._tmux = lambda *a: subprocess.CompletedProcess(a, 1, "", "error")
debe("tmux falla → True (no se da por cerrada)", existe("@9") is True)
shell._tmux = real
shell.existe = lambda wid: False
shell.libre = lambda wid: False
relevo._pendientes.clear()
relevo._pendientes["ag"] = {"wid": "@9", "idioma": "es", "detalle": True, "ultimo": 1000.0, "libre_desde": None,
                            "items": [{"cmd": "aws elbv2 modify-listener", "marca": 5, "salida": None}]}
escritos = []
estado_de = lambda ag: (True, "en_pausa")
escribir = lambda ag, texto: escritos.append(texto) or True
relevo.tick(estado_de, escribir, ahora=1010.0)
relevo.tick(estado_de, escribir, ahora=1020.0)
debe("terminal cerrada: entrega el relevo sin salida", len(escritos) == 1 and "aws elbv2 modify-listener" in escritos[0]
     and "ag" not in relevo._pendientes)
sys.exit(1 if f else 0)
PY

echo "3. panel.estado_para_relevo sin Stop"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
import panel, auto, shell
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
quieta = getattr(panel, "RELEVO_QUIETA", 0)
debe("RELEVO_QUIETA ≥ 60 s", quieta >= 60)
caja = "──────────\n❯\xa0\n──────────\n  ? for shortcuts"
pant = {"v": "⏺ API Error: Connection lost\n\n" + caja}
seg = {"v": quieta + 5}
estado = {"v": "trabajando"}
panel.ligero = lambda: [{"agente": "ag", "viva": True, "estado": estado["v"]}]
panel.config.de_agente = lambda ag: {"motor": "claude"}
shell.ventana_agente = lambda s, ag: "@3"
auto._capturar = lambda wid: pant["v"]
panel.estado_por_pantalla = lambda ag: ("en_pausa" if seg["v"] >= 10 else "trabajando", seg["v"])
debe("trabajando, pantalla quieta y caja vacía → en_pausa", panel.estado_para_relevo("ag") == (True, "en_pausa"))
seg["v"] = 20
debe("quieta poco tiempo → trabajando", panel.estado_para_relevo("ag") == (True, "trabajando"))
seg["v"] = quieta + 5
pant["v"] = "✻ Pensando… (esc to interrupt)\n" + caja
debe("con «esc to interrupt» → trabajando", panel.estado_para_relevo("ag") == (True, "trabajando"))
pant["v"] = "⏺ hecho\n\n──────────\n❯\xa0texto a medias\n──────────\n"
debe("con texto en la caja → trabajando", panel.estado_para_relevo("ag") == (True, "trabajando"))
pant["v"] = caja
estado["v"] = "te_necesita"
debe("otros estados no se tocan", panel.estado_para_relevo("ag") == (True, "te_necesita"))
estado["v"] = "trabajando"
panel.config.de_agente = lambda ag: {"motor": "codex"}
debe("solo para Claude (Codex ya decide por pantalla)", panel.estado_para_relevo("ag") == (True, "trabajando"))
sys.exit(1 if f else 0)
PY

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
