#!/usr/bin/env bash
# Historial de la consola configurable (líneas que se pueden subir).
#
# Contrato que fijan estas pruebas:
#   config     clave `historial` (líneas) en la global y en cada agente: 2000 por defecto,
#              entre 100 y 50000; el agente nace con la global y puede cambiarla.
#   tmux       guarda el mayor historial de la configuración (global y agentes): en tmux 3.8
#              history-limit es de la sesión y se aplica en vivo a todas sus ventanas. La
#              ventana del agente (lanzar y reanudar) y su terminal propia se abren con él,
#              también sin sesión previa y sin dejar ventanas auxiliares. Guardar la
#              configuración en el panel lo fija en la sesión.
#   panel      la consola y la terminal del panel muestran el historial de cada agente (antes, 150).
#   html       Configuración › Agentes (y Ajustes del agente, que usan el mismo formulario)
#              trae #aj-historial; claves historial_label e historial_ayuda en los 5 idiomas.
#
#   tests/historial.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DT="${DIXI_TOWER_BIN:-$AQUI/dixi-tower}"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-historial.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" DIXI_TOWER_SESSION="dixi-tower-historial-$$" DIXI_TOWER_NOTIFY=0
unset DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
export PATH="$T/bin:$PATH" LANG=en_US.UTF-8
fallos=0
ok()   { echo "  ok   $1"; }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 4 | sed 's/^/         | /'; fi
}
# Servidor tmux propio: las ventanas heredan el entorno del servidor, no el de la prueba. Con
# el servidor de otra prueba (o el del usuario) no encontrarían el motor falso de $T/bin.
TMUX_TMPDIR="$(mktemp -d /tmp/dth.XXXXXX)"; export TMUX_TMPDIR; unset TMUX
limpiar() { tmux kill-server 2>/dev/null; rm -rf "$T" "$TMUX_TMPDIR"; }
trap limpiar EXIT
S="$DIXI_TOWER_SESSION"

mkdir -p "$T/bin" "$T/proyectos/simple"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
echo hola > "$T/proyectos/simple/README.md"
(cd "$T/proyectos/simple" && git init -q -b main . && git add -A && git -c user.name=t -c user.email=t@t commit -q -m init)
echo "Fix the README" > "$T/encargo.txt"
limite() { tmux display-message -p -t "=$S:=$1" '#{history_limit}' 2>/dev/null; }
py() { (cd "$SRC" && python3 -B -c "$1"); }

echo "1. Configuración"
debe "2000 por defecto" "py 'import config; assert config.global_()[\"historial\"] == 2000'"
debe "entre 100 y 50000; un valor raro deja el anterior" "py '
import config
n = config.normalizar
assert n({\"historial\": 50})[\"historial\"] == 100
assert n({\"historial\": 999999})[\"historial\"] == 50000
assert n({\"historial\": \"x\"}, dict(config.PREDETERMINADA, historial=3000))[\"historial\"] == 3000
assert n({\"historial\": 7000})[\"historial\"] == 7000'"
debe "se guarda en la global" "py 'import config; config.guardar_global({\"historial\": 5000}); assert config.global_()[\"historial\"] == 5000'"

echo "2. tmux"
tmux kill-session -t "=$S" 2>/dev/null
debe "lanzar sin sesión previa: la ventana del agente nace con el historial global" "'$DT' launch simple free --instruction '$T/encargo.txt' >/dev/null && [ \"\$(limite simple)\" = 5000 ]"
debe "no queda ninguna ventana auxiliar" "[ \"\$(tmux list-windows -t '=$S' -F '#W' | tr '\n' ' ')\" = 'simple ' ]"
py 'import config; config.guardar_global({"historial": 300})'
debe "otro agente con una global menor: tmux guarda el mayor para los dos" "'$DT' launch simple free --instruction '$T/encargo.txt' >/dev/null && [ \"\$(limite simple@2)\" = 5000 ] && [ \"\$(limite simple)\" = 5000 ] || { echo \"simple@2=\$(limite simple@2) simple=\$(limite simple)\"; false; }"
py 'import config; c = config.de_agente("simple"); c["historial"] = 700; config.guardar_agente("simple", c)'
debe "el máximo pasa a 700 (global 300, simple 700, simple@2 300)" "py 'import config; assert config.historial_tmux() == 700, config.historial_tmux()'"
debe "reanudar aplica el historial propio del agente" "'$DT' stop simple >/dev/null && '$DT' resume simple >/dev/null && [ \"\$(limite simple)\" = 700 ]"
debe "la terminal propia del agente usa su historial" "py '
import shell, os
wid = shell.abrir(os.environ[\"DIXI_TOWER_SESSION\"], \"simple\")
import subprocess
v = subprocess.run([\"tmux\", \"display-message\", \"-p\", \"-t\", wid, \"#{history_limit}\"], capture_output=True, text=True).stdout.strip()
assert v == \"700\", v'"
tmux kill-session -t "=$S" 2>/dev/null
debe "terminal sin sesión previa: también con su historial y sin ventana auxiliar" "py '
import shell, os, subprocess
s = os.environ[\"DIXI_TOWER_SESSION\"]
wid = shell.abrir(s, \"simple\")
v = subprocess.run([\"tmux\", \"display-message\", \"-p\", \"-t\", wid, \"#{history_limit}\"], capture_output=True, text=True).stdout.strip()
n = subprocess.run([\"tmux\", \"list-windows\", \"-t\", \"=\" + s, \"-F\", \"#W\"], capture_output=True, text=True).stdout.split()
assert v == \"700\" and n == [\"~simple\"], (v, n)'"

debe "guardar en el panel fija el máximo en la sesión" "py '
import panel
c = panel.config.de_agente(\"simple\"); c[\"historial\"] = 9000
assert panel.accion({\"guardar_config\": True, \"agente\": \"simple\", \"config\": c, \"_idioma\": \"es\"})[0] == 200
c[\"historial\"] = 700
assert panel.accion({\"guardar_config\": True, \"agente\": \"simple\", \"config\": c, \"_idioma\": \"es\"})[0] == 200' && [ \"\$(tmux show-options -v -t '=$S:' history-limit)\" = 700 ]"

echo "3. Panel"
WID="$(tmux list-windows -t "=$S" -F '#{window_id} #W' | awk '$2=="~simple"{print $1}')"
tmux send-keys -t "$WID" 'seq 1 600' Enter
for _ in $(seq 1 30); do tmux capture-pane -p -t "$WID" | grep -qx 600 && break; sleep 0.2; done
debe "la terminal del panel muestra todo el historial del agente" "py '
import re, panel
h = re.sub(r\"<[^>]+>\", \"\", panel.shell_html(\"es\", \"simple\")[0])
lineas = h.splitlines()
assert \"5\" in lineas and \"600\" in lineas, lineas[:3]'"

echo "4. HTML y claves"
debe "#aj-historial en Configuración › Agentes, en los 5 idiomas" "py '
import panel, re
for i in (\"es\", \"en\", \"pt\", \"fr\", \"de\"):
    h = panel.pagina(i)
    a = h[h.index(\"id=\\\"pan-agentes\\\"\"):]
    a = a[:a.index(\"role=\\\"tabpanel\\\"\")]
    assert re.search(r\"<input[^>]*id=\\\"aj-historial\\\"[^>]*min=\\\"100\\\"[^>]*max=\\\"50000\\\"\", a), i
    assert panel.CAT[i].get(\"historial_label\") and panel.CAT[i].get(\"historial_ayuda\"), i'"

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
