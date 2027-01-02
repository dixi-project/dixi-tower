#!/usr/bin/env bash
# La carpeta de trabajo de un agente es la que le dio el lanzador, no donde esté su shell.
#
# Contrato que fijan estas pruebas (estado-hook, campo `worktree` del estado):
#   - si el estado ya tiene una carpeta dentro de <datos>/worktrees y existe, un evento con otro
#     `cwd` (la raíz del proyecto, una subcarpeta, /tmp) NO la cambia
#   - si el estado quedó con una carpeta de fuera (versiones anteriores la pisaban con el `cwd`),
#     se repara con el worktree de git que tiene la rama del agente, si está dentro de
#     <datos>/worktrees
#   - sin carpeta registrada, se toma el `cwd` del evento, como antes
#   - con la carpeta reparada, la terminal del panel (`shell.worktree`) la acepta
#
#   tests/carpeta-del-agente.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-cda.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_AGENTES_HOME="$T/datos" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/datos/worktrees/proy"
git -c init.defaultBranch=main init -q "$T/repo"
git -C "$T/repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m raiz
git -C "$T/repo" worktree add -q -b agente/tarea-1 "$T/datos/worktrees/proy/libre-1" >/dev/null 2>&1
mkdir -p "$T/datos/worktrees/proy/libre-1/sub"

python3 -B - <<'PY'
import json, os, subprocess, sys
SRC, T = os.environ["SRC"], os.environ["T"]
sys.path.insert(0, SRC)
ruta = os.path.join(T, "datos", "estado", "proy.json")
WT, REPO = os.path.join(T, "datos", "worktrees", "proy", "libre-1"), os.path.join(T, "repo")
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def hook(cwd, previo, evento="PostToolUse"):
    json.dump(previo, open(ruta, "w"))
    env = dict(os.environ, DIXI_AGENTE_PROYECTO="proy", DIXI_AGENTE_RAMA="agente/tarea-1")
    ev = {"hook_event_name": evento, "session_id": "s1", "cwd": cwd, "tool_name": "Bash", "tool_input": {"command": "ls"}}
    subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "estado-hook.py")], input=json.dumps(ev),
                   capture_output=True, text=True, env=env)
    return json.load(open(ruta)).get("worktree")
base = {"estado": "trabajando", "rama": "agente/tarea-1", "worktree": WT}
for nombre, cwd in (("la raíz del proyecto", REPO), ("una subcarpeta", os.path.join(WT, "sub")), ("otra carpeta", T)):
    debe(f"no cambia con el cwd en {nombre}", hook(cwd, base) == WT)
debe("tampoco al terminar el turno", hook(REPO, base, "Stop") == WT)
debe("repara una carpeta de fuera con el worktree de la rama", hook(REPO, dict(base, worktree=REPO)) == WT)
debe("la repara aunque el cwd sea el worktree", hook(WT, dict(base, worktree=REPO)) == WT)
debe("sin carpeta registrada toma el cwd", hook(WT, {"estado": "trabajando"}) == WT)
debe("una carpeta registrada que ya no existe se sustituye por el cwd", hook(WT, dict(base, worktree=WT + "-borrado")) == WT)
import shell
hook(REPO, dict(base, worktree=REPO))
debe("la terminal del panel acepta la carpeta reparada", shell.worktree("proy") == os.path.realpath(WT))
sys.exit(1 if f else 0)
PY
r=$?
[ $r = 0 ] && echo "Todo pasó." || echo "Hubo fallos."
exit $r
