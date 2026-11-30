#!/usr/bin/env bash
# Pruebas de la terminal propia por agente y de los comandos propuestos:
# GET /<idioma>/shell/<agente>, GET /<idioma>/propuestos/<agente>, cabeceras
# X-Propuestos / X-Shell / X-Shell-Libre y POST /api/accion {"shell": agente, "op": ...}.
#
# Como tests/configuracion.sh: todo ocurre en una carpeta temporal, con un motor falso
# (no abre ninguna sesion de modelo), una sesion tmux propia y un panel propio en un
# puerto libre. Ademas el servidor de tmux es propio (TMUX_TMPDIR): no se toca ninguna
# ventana de agentes reales. Compatible con bash 3.2 (macOS) y con Ubuntu.
#
#   tests/terminal.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Con DIXI_TOWER_BIN y DIXI_TOWER_SRC se prueba una instalacion en vez del repositorio.
DT="${DIXI_TOWER_BIN:-$AQUI/dixi-tower}"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-term.XXXXXX")"
T="$(cd "$T" && pwd -P)"     # ruta fisica: las comparaciones no dependen de /var -> /private/var
# Socket de tmux en una ruta corta (el limite de sockets unix en macOS es de ~100 caracteres).
TM_DIR="$(mktemp -d /tmp/dtt.XXXXXX)"
export T SRC AQUI TM_DIR
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" DIXI_TOWER_SESSION="dixi-tower-term-$$"
export TMUX_TMPDIR="$TM_DIR" SHELL=/bin/bash
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset TMUX TMUX_PANE DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES \
      DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTES_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR EMAIL
export PATH="$T/bin:$PATH" LANG=en_US.UTF-8
fallos=0 aciertos=0
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 8 | cut -c1-240 | sed 's/^/         | /'; fi
  return 0
}
limpiar() {
  [ -s "$T/panel.pid" ] && kill "$(cat "$T/panel.pid")" 2>/dev/null
  tmux kill-server 2>/dev/null          # el servidor es propio (TMUX_TMPDIR)
  chmod -R u+rwx "$T" 2>/dev/null
  rm -rf "$T" "$TM_DIR"
}
trap limpiar EXIT

E="$DIXI_TOWER_HOME/estado"; R="$DIXI_TOWER_HOME/run"
export E R
mkdir -p "$T/bin" "$T/casa" "$T/p/ag" "$T/p/el" "$T/aux" "$DIXI_TOWER_HOME"
printf '[user]\n\tname = Prueba\n\temail = prueba@example.com\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
for r in ag el; do echo hola > "$T/p/$r/README.md"; (cd "$T/p/$r" && git init -q -b main . && git add -A && git commit -q -m init); done
echo "Fix the README" > "$T/encargo.txt"

# Motor falso: imprime una consola con la estructura de la TUI de Claude Code y se queda vivo.
# Cada agente puede tener su propia consola: consola-<agente con @ cambiado por _>.txt.
cat > "$T/bin/claude" <<EOF
#!/usr/bin/env bash
[ "\${1:-}" = --version ] && { echo "claude fake"; exit 0; }
f="$T/consola-\${DIXI_AGENTE_ID//@/_}.txt"; [ -f "\$f" ] || f="$T/consola.txt"
cat "\$f"
sleep 300
EOF
chmod +x "$T/bin/claude"
cp "$T/bin/claude" "$T/bin/codex"
CAJA='────────────────────────────────────────────────────────────'
cat > "$T/consola.txt" <<EOF
❯ prepara la entrega

⏺ Para probarlo en tu máquina:

  echo hola > marca.txt
  rm -rf nada
  cat > h.txt <<'EOF'
  uno
  EOF

  Luego revisa el resultado.

$CAJA
❯
$CAJA
  ? for shortcuts
EOF
cat > "$T/consola-ag_2.txt" <<EOF
❯ otra cosa

⏺ Solo esto:

  echo otro > otro.txt

$CAJA
❯
$CAJA
  ? for shortcuts
EOF

py()  { (cd "$SRC" && python3 -B -); }
# tm SEGUNDOS comando...: como timeout, que macOS no trae.
cat > "$T/aux/tm.py" <<'PY'
import subprocess, sys
try:
    sys.exit(subprocess.run(sys.argv[2:], timeout=float(sys.argv[1])).returncode)
except subprocess.TimeoutExpired:
    print("tiempo agotado: " + " ".join(sys.argv[2:4]), file=sys.stderr)
    sys.exit(124)
PY
tm() { python3 "$T/aux/tm.py" "$@"; }
# espera SEGUNDOS 'comando': 0 si el comando tiene exito antes de que pase el plazo.
espera() {
  local n=$(( $1 * 4 )) i=0
  while [ "$i" -lt "$n" ]; do
    eval "$2" >/dev/null 2>&1 && return 0
    sleep 0.25; i=$((i + 1))
  done
  return 1
}

# acc IDIOMA [--sin-token|--token-malo|--host H|--origin O|--json JSON] clave=valor...
# Imprime el codigo HTTP y, en las lineas siguientes, el cuerpo. true/false se envian como booleanos.
cat > "$T/aux/acc.py" <<'PY'
import http.client, json, os, sys
puerto, idioma, resto = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
cab = {"X-Idioma": idioma, "Content-Type": "application/json", "Origin": f"http://127.0.0.1:{puerto}"}
try:
    cab["X-Panel-Token"] = open(os.environ["DIXI_TOWER_HOME"] + "/panel.token").read().strip()
except OSError:
    cab["X-Panel-Token"] = ""
cuerpo, crudo = {}, None
i = 0
while i < len(resto):
    a = resto[i]
    if a == "--sin-token": cab.pop("X-Panel-Token")
    elif a == "--token-malo": cab["X-Panel-Token"] = "mal"
    elif a == "--host": cab["Host"] = resto[i + 1]; i += 1
    elif a == "--origin": cab["Origin"] = resto[i + 1]; i += 1
    elif a == "--json": crudo = resto[i + 1].encode(); i += 1
    else:
        k, v = a.split("=", 1)
        cuerpo[k] = True if v == "true" else False if v == "false" else v
    i += 1
c = http.client.HTTPConnection("127.0.0.1", puerto, timeout=30)
c.request("POST", "/api/accion", crudo if crudo is not None else json.dumps(cuerpo).encode(), cab)
r = c.getresponse()
print(r.status)
print(r.read().decode())
PY
# get RUTA [--host H]: linea 1 = codigo; luego "H <cabecera>: <valor>" de las X-*; luego "---" y el cuerpo.
cat > "$T/aux/get.py" <<'PY'
import http.client, sys
puerto, ruta, resto = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
cab = {}
if resto[:1] == ["--host"]:
    cab["Host"] = resto[1]
c = http.client.HTTPConnection("127.0.0.1", puerto, timeout=30)
c.request("GET", ruta, headers=cab)
r = c.getresponse()
cuerpo = r.read().decode("utf-8", "replace")
print(r.status)
for k, v in r.getheaders():
    if k.lower().startswith("x-"):
        print(f"H {k}: {v}")
print("---")
print(cuerpo)
PY
cat > "$T/aux/frag.py" <<'PY'
# Lee el HTML de /propuestos de la variable CUERPO y escribe, una por linea, cada data-cmd normalizado.
import os, sys
from html.parser import HTMLParser
class P(HTMLParser):
    def __init__(self):
        super().__init__(); self.cmds = []; self.codes = []; self._code = None
    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if "data-cmd" in d: self.cmds.append(" ".join(d["data-cmd"].split()))
        if tag == "code": self._code = []
    def handle_endtag(self, tag):
        if tag == "code" and self._code is not None:
            self.codes.append(" ".join("".join(self._code).split())); self._code = None
    def handle_data(self, data):
        if self._code is not None: self._code.append(data)
p = P(); p.feed(os.environ["CUERPO"])
if sys.argv[1:] == ["codes"]:
    print("\n".join(sorted(p.codes)))
else:
    print("\n".join(sorted(p.cmds)))
PY

cod()    { printf '%s\n' "$1" | head -1; }
cuerpo() { printf '%s\n' "$1" | tail -n +2; }
hdr()    { printf '%s\n' "$1" | sed -n "s/^H $2: //p" | head -1 | tr -d '\r'; }
cuerpo_get() { printf '%s\n' "$1" | sed '1,/^---$/d'; }

# Panel real en un puerto libre, con la misma carpeta de datos temporal.
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
acc() { tm 60 python3 "$T/aux/acc.py" "$P" "$@"; }
get() { tm 60 python3 "$T/aux/get.py" "$P" "$@"; }
arranca_panel() {
  python3 -B "$SRC/panel.py" "$P" >>"$T/panel.log" 2>&1 &
  echo $! > "$T/panel.pid"
  espera 15 "curl -s -m 1 http://127.0.0.1:$P/es/lista"
}
arranca_panel || echo "  (el panel de prueba no arranco: $(tail -n 2 "$T/panel.log" | tr '\n' ' '))"

# Atajos
sh_op()   { acc en shell="$1" op="$2" "${@:3}"; }                    # sh_op AGENTE OP [clave=valor...]
ventanas() { tmux list-windows -t "=$DIXI_TOWER_SESSION" -F '#{window_id}|#{@dixi_terminal}|#W' 2>/dev/null; }
n_terms() { ventanas | awk -F'|' -v a="$1" '$2 == a' | wc -l | tr -d ' '; }      # terminales con @dixi_terminal=AGENTE
n_terms_todas() { ventanas | awk -F'|' '$2 != ""' | wc -l | tr -d ' '; }
nombre_term() { ventanas | awk -F'|' -v a="$1" '$2 == a {print $3}'; }
vivas()   { tmux list-windows -t "=$DIXI_TOWER_SESSION" -F '#W' 2>/dev/null; }
wt()      { python3 -c "import json,os,sys; print(json.load(open(os.environ['E'] + '/' + sys.argv[1] + '.json'))['worktree'])" "$1"; }
cab_shell() { hdr "$(get "/es/shell/$1")" "$2"; }                       # cab_shell AGENTE X-Shell
libre()   { [ "$(cab_shell "$1" X-Shell-Libre)" = 1 ]; }
abierta() { [ "$(cab_shell "$1" X-Shell)" = 1 ]; }
n_prop()  { hdr "$(get "/es/terminal/$1")" X-Propuestos; }
# ejecutar con reintento breve si la terminal aun esta ocupada: imprime el ultimo codigo
ejecuta() {
  local r i=0
  while [ "$i" -lt 20 ]; do
    r="$(sh_op "$1" ejecutar "texto=$2")"
    [ "$(cod "$r")" != 409 ] && break
    sleep 0.25; i=$((i + 1))
  done
  cod "$r"
}

echo "Terminal propia por agente y comandos propuestos"

# ── Lanzar los agentes de prueba ─────────────────────────────────────────────
lanzado=1
tm 120 "$DT" launch "$T/p/ag" free --instruction "$T/encargo.txt" >/dev/null 2>&1 || lanzado=0     # ag
tm 120 "$DT" launch "$T/p/ag" free --instruction "$T/encargo.txt" >/dev/null 2>&1 || lanzado=0     # ag@2
tm 120 "$DT" launch "$T/p/el" free --instruction "$T/encargo.txt" >/dev/null 2>&1 || lanzado=0     # el
[ "$lanzado" = 1 ] && vivas | grep -qx ag && vivas | grep -qx 'ag@2' && vivas | grep -qx el ||
  echo "  (no se pudieron lanzar los agentes de prueba: $(vivas | tr '\n' ' '))"
for a in ag 'ag@2' el; do
  espera 20 "tmux capture-pane -p -t '=$DIXI_TOWER_SESSION:$a' | grep -q 'for shortcuts'"
done
# Un servidor contaminado: las terminales no deben heredar las variables del agente.
tmux set-environment -g DIXI_AGENTE 1
tmux set-environment -g DIXI_AGENTE_ID fuga
tmux set-environment -g DIXI_AGENTE_PROYECTO fuga
tmux set-environment -g DIXI_AGENTES_DIR /nada

# ── 1. Comandos propuestos: GET /<idioma>/propuestos/<agente> ────────────────
t_propuestos_get() {
  local r h i=0 cuerpo_
  # La lista se calcula en segundo plano (cache ~3 s): se espera a que aparezca.
  while [ "$i" -lt 60 ]; do
    r="$(get /es/propuestos/ag)"
    [ "$(cod "$r")" = 200 ] && cuerpo_get "$r" | grep -q 'data-cmd' && break
    sleep 0.25; i=$((i + 1))
  done
  [ "$(cod "$r")" = 200 ] || { echo "codigo $(cod "$r")"; return 1; }
  cuerpo_="$(cuerpo_get "$r")"
  [ "$(CUERPO="$cuerpo_" python3 "$T/aux/frag.py")" = "$(printf '%s\n' "cat > h.txt <<'EOF' uno EOF" "echo hola > marca.txt" "rm -rf nada")" ] ||
    { echo "data-cmd: $(CUERPO="$cuerpo_" python3 "$T/aux/frag.py" | tr '\n' '|')"; return 1; }
  [ "$(CUERPO="$cuerpo_" python3 "$T/aux/frag.py" codes)" = "$(CUERPO="$cuerpo_" python3 "$T/aux/frag.py")" ] ||
    { echo "el <code> no coincide con data-cmd"; return 1; }
  # texto exacto escapado: nada de HTML crudo ni de redirecciones sin escapar
  case "$cuerpo_" in *"<<"*|*" > marca.txt"*) echo "HTML sin escapar"; return 1 ;; esac
  printf '%s' "$cuerpo_" | grep -q 'Riesgo' || { echo "falta la insignia de riesgo (es)"; return 1; }
  printf '%s' "$cuerpo_" | grep -Eqi '(^|[^a-z-])disabled([^a-z-]|$)' || { echo "el no ejecutable (heredoc) debe llevar la casilla desactivada"; return 1; }
  printf '%s' "$cuerpo_" | grep -Eqi '(^|[^a-z-])checked([^a-z-]|$)' && { echo "ninguna casilla debe venir marcada"; return 1; }
  # en ingles tambien, con los mismos comandos
  r="$(get /en/propuestos/ag)"
  [ "$(cod "$r")" = 200 ] && [ "$(CUERPO="$(cuerpo_get "$r")" python3 "$T/aux/frag.py" | wc -l | tr -d ' ')" = 3 ] || { echo "en: $(cod "$r")"; return 1; }
  # X-Propuestos: ejecutables sin enviar (el heredoc no cuenta)
  espera 20 "[ \"\$(n_prop ag)\" = 2 ]" || { echo "X-Propuestos=$(n_prop ag), esperado 2"; return 1; }
  [ "$(n_prop 'ag@2')" = 1 ] || espera 20 "[ \"\$(n_prop 'ag@2')\" = 1 ]" || { echo "ag@2: X-Propuestos=$(n_prop 'ag@2'), esperado 1"; return 1; }
  [ "$(cod "$(get /es/propuestos/noexiste)")" = 404 ]
}
debe "1. GET propuestos: 3 filas con data-cmd = <code> escapado, riesgo con texto, heredoc desactivado, ninguna marcada; X-Propuestos=2 (ag) y 1 (ag@2); agente desconocido 404" t_propuestos_get

# ── 2. Abrir la terminal ─────────────────────────────────────────────────────
t_abrir() {
  local r f
  [ "$(n_terms ag)" = 0 ] && [ "$(cab_shell ag X-Shell)" = 0 ] || { echo "ya habia terminal antes de abrir"; return 1; }
  r="$(sh_op ag abrir)"
  [ "$(cod "$r")" = 200 ] || { echo "abrir: $r"; return 1; }
  [ "$(n_terms ag)" = 1 ] && [ "$(nombre_term ag)" = "~ag" ] || { echo "ventanas: $(ventanas | tr '\n' ' ')"; return 1; }
  r="$(sh_op ag abrir)"
  [ "$(cod "$r")" = 200 ] && [ "$(n_terms ag)" = 1 ] || { echo "abrir dos veces debe reutilizar: $r / $(n_terms ag)"; return 1; }
  espera 15 "abierta ag && libre ag" || { echo "X-Shell=$(cab_shell ag X-Shell) X-Shell-Libre=$(cab_shell ag X-Shell-Libre)"; return 1; }
  # cwd = worktree del agente, shell de login, sin variables del agente (el servidor las tiene puestas)
  [ "$(tmux show-environment -g DIXI_AGENTE 2>/dev/null)" = "DIXI_AGENTE=1" ] || { echo "el servidor no esta contaminado: la prueba no vale"; return 1; }
  sh_op ag texto "texto=pwd -P > $T/pwd-ag.txt; env > $T/env-ag.txt; shopt -q login_shell && echo login > $T/login-ag.txt" >/dev/null
  espera 15 "[ -s '$T/login-ag.txt' ] && [ -s '$T/env-ag.txt' ] && [ -s '$T/pwd-ag.txt' ]" || { echo "la terminal no ejecuto el texto: $(ls "$T" | tr '\n' ' ')"; return 1; }
  [ "$(cat "$T/pwd-ag.txt")" = "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$(wt ag)")" ] || { echo "cwd: $(cat "$T/pwd-ag.txt")"; return 1; }
  grep -Eq '^(DIXI_AGENTE=|DIXI_AGENTE_|DIXI_AGENTES_DIR=)' "$T/env-ag.txt" && { grep -E '^DIXI_' "$T/env-ag.txt"; return 1; }
  grep -q '^PATH=' "$T/env-ag.txt"
}
debe "2. abrir: ventana ~ag con @dixi_terminal=ag, cwd=worktree, shell de login, sin DIXI_AGENTE*; abrir dos veces reutiliza" t_abrir

# ── 3. Ejecutar un comando propuesto ─────────────────────────────────────────
t_ejecutar_eco() {
  local r w
  w="$(wt ag)"
  [ "$(ejecuta ag 'echo hola > marca.txt')" = 200 ] || { echo "ejecutar echo hola > marca.txt no dio 200"; return 1; }
  espera 15 "[ \"\$(cat '$w/marca.txt' 2>/dev/null)\" = hola ]" || { echo "no se creo marca.txt"; return 1; }
  # pasa a «enviado»: la fila lo dice y X-Propuestos baja a 1
  espera 20 "[ \"\$(n_prop ag)\" = 1 ]" || { echo "X-Propuestos=$(n_prop ag), esperado 1"; return 1; }
  espera 20 "get /es/propuestos/ag | grep -qi enviado" || { echo "la fila no dice «enviado»"; return 1; }
  [ "$(ejecuta ag 'rm -rf nada')" = 200 ] || { echo "rm -rf nada no se pudo ejecutar"; return 1; }
  espera 20 "[ \"\$(n_prop ag)\" = 0 ]" || { echo "X-Propuestos=$(n_prop ag), esperado 0"; return 1; }
  [ -z "$(git -C "$w" status --porcelain | grep -v 'marca.txt')" ]
}
debe "3. ejecutar un propuesto: lo corre en la terminal (marca.txt), pasa a «enviado» y X-Propuestos baja a 1 y luego a 0" t_ejecutar_eco

# ── 3b. Reiniciar el panel no vuelve a ofrecer lo ya enviado ─────────────────
# Caso real: el comando propuesto reinicia el propio panel; al volver seguia como pendiente.
t_enviado_sobrevive_reinicio() {
  [ -s "$DIXI_TOWER_HOME/enviados.json" ] || { echo "no se guardo enviados.json"; return 1; }
  kill "$(cat "$T/panel.pid")" 2>/dev/null; sleep 0.5
  arranca_panel || { echo "el panel no volvio"; return 1; }
  espera 20 "get /es/propuestos/ag | grep -qi enviado" || { echo "tras reiniciar la fila ya no dice «enviado»"; return 1; }
  [ "$(n_prop ag)" = 0 ] || espera 20 "[ \"\$(n_prop ag)\" = 0 ]" || { echo "tras reiniciar X-Propuestos=$(n_prop ag), esperado 0"; return 1; }
}
debe "3b. tras reiniciar el panel, lo ya enviado sigue «enviado» y X-Propuestos sigue en 0" t_enviado_sobrevive_reinicio

# ── 4. Rechazos de ejecutar ──────────────────────────────────────────────────
t_ejecutar_rechazos() {
  local r larga
  r="$(sh_op ag ejecutar "texto=echo no-detectado > $T/no.txt")"
  [ "$(cod "$r")" = 409 ] || { echo "no detectado: $r"; return 1; }
  # la validacion de forma va antes que la pertenencia
  r="$(sh_op ag ejecutar "texto=echo a"$'\x1b'"b")";   [ "$(cod "$r")" = 400 ] || { echo "ESC: $r"; return 1; }
  r="$(sh_op ag ejecutar "texto=echo a"$'\n'"touch $T/no.txt")"; [ "$(cod "$r")" = 400 ] || { echo "salto de linea: $r"; return 1; }
  r="$(sh_op ag ejecutar "texto=echo a"$'\r'"b")";     [ "$(cod "$r")" = 400 ] || { echo "CR: $r"; return 1; }
  r="$(sh_op ag ejecutar "texto=echo a"$'\x7f'"b")";   [ "$(cod "$r")" = 400 ] || { echo "DEL: $r"; return 1; }
  r="$(acc en --json '{"shell":"ag","op":"ejecutar","texto":"echo a\u0000b"}')"; [ "$(cod "$r")" = 400 ] || { echo "NUL: $r"; return 1; }
  larga="echo $(python3 -c 'print("a" * 4001)')"
  r="$(sh_op ag ejecutar "texto=$larga")";             [ "$(cod "$r")" = 400 ] || { echo ">4000: $(cod "$r")"; return 1; }
  r="$(sh_op ag ejecutar "texto=")";                   [ "$(cod "$r")" = 400 ] || { echo "vacio: $r"; return 1; }
  r="$(acc en --json '{"shell":"ag","op":"ejecutar","texto":123}')"; [ "$(cod "$r")" = 400 ] || { echo "no texto: $r"; return 1; }
  r="$(sh_op ag texto "texto=echo a"$'\n'"b")";        [ "$(cod "$r")" = 400 ] || { echo "texto con salto: $r"; return 1; }
  r="$(sh_op ag texto "texto=")";                      [ "$(cod "$r")" = 400 ] || { echo "texto vacio: $r"; return 1; }
  r="$(sh_op ag borrar)";                              [ "$(cod "$r")" = 400 ] || { echo "op desconocida: $r"; return 1; }
  r="$(acc en --json '{"shell":"ag"}')";               [ "$(cod "$r")" = 400 ] || { echo "sin op: $r"; return 1; }
  # cada agente solo ejecuta lo de SU lista
  r="$(sh_op ag ejecutar "texto=echo otro > otro.txt")";      [ "$(cod "$r")" = 409 ] || { echo "ag con la lista de ag@2: $r"; return 1; }
  r="$(sh_op 'ag@2' ejecutar "texto=echo hola > marca.txt")"; [ "$(cod "$r")" = 409 ] || { echo "ag@2 con la lista de ag: $r"; return 1; }
  [ ! -e "$T/no.txt" ] && [ ! -e "$(wt ag)/otro.txt" ] && [ ! -e "$(wt 'ag@2')/marca.txt" ]
}
debe "4. ejecutar rechaza: no detectado 409; ESC, salto de linea, CR, DEL, NUL, >4000, vacio y no texto 400; op ausente/desconocida 400; lista de otro agente 409" t_ejecutar_rechazos

# ── 5. ag@2 no ve la terminal de ag ──────────────────────────────────────────
t_aislamiento() {
  local r
  [ "$(cab_shell 'ag@2' X-Shell)" = 0 ] || { echo "ag@2 ve la terminal de ag"; return 1; }
  r="$(sh_op 'ag@2' texto "texto=touch $T/no-debe.txt")"
  [ "$(cod "$r")" != 200 ] || { echo "texto a ag@2 sin terminal dio 200"; return 1; }
  sleep 1; [ ! -e "$T/no-debe.txt" ] || { echo "el texto de ag@2 llego a la terminal de ag"; return 1; }
  r="$(sh_op 'ag@2' abrir)"
  [ "$(cod "$r")" = 200 ] && [ "$(n_terms 'ag@2')" = 1 ] && [ "$(n_terms ag)" = 1 ] && [ "$(nombre_term 'ag@2')" = "~ag@2" ] ||
    { echo "abrir ag@2: $r / $(ventanas | tr '\n' ' ')"; return 1; }
  espera 15 "abierta 'ag@2' && libre 'ag@2'" || return 1
  sh_op 'ag@2' texto "texto=pwd -P > $T/pwd-ag2.txt" >/dev/null
  espera 15 "[ -s '$T/pwd-ag2.txt' ]" || return 1
  [ "$(cat "$T/pwd-ag2.txt")" = "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$(wt 'ag@2')")" ] &&
  [ "$(wt ag)" != "$(wt 'ag@2')" ] || { echo "cwd de ag@2: $(cat "$T/pwd-ag2.txt")"; return 1; }
  [ "$(cab_shell ag X-Shell)" = 1 ]
}
debe "5. ag@2 no ve la terminal de ag (X-Shell 0, el texto no le llega); abrir ag@2 crea ~ag@2 aparte con su worktree" t_aislamiento

# ── 6. Terminal ocupada ──────────────────────────────────────────────────────
t_ocupada() {
  local r w
  w="$(wt 'ag@2')"
  sh_op 'ag@2' texto "texto=sleep 30" >/dev/null
  espera 10 "[ \"\$(cab_shell 'ag@2' X-Shell-Libre)\" = 0 ]" || { echo "X-Shell-Libre no pasa a 0 con sleep"; return 1; }
  r="$(sh_op 'ag@2' ejecutar "texto=echo otro > otro.txt")"
  [ "$(cod "$r")" = 409 ] || { echo "ocupada: $r"; return 1; }
  [ ! -e "$w/otro.txt" ] || { echo "se ejecuto con la terminal ocupada"; return 1; }
  r="$(sh_op 'ag@2' tecla tecla=C-c)"
  [ "$(cod "$r")" = 200 ] || { echo "C-c: $r"; return 1; }
  espera 10 "libre 'ag@2'" || { echo "C-c no libero la terminal"; return 1; }
  [ "$(ejecuta 'ag@2' 'echo otro > otro.txt')" = 200 ] || return 1
  espera 15 "[ \"\$(cat '$w/otro.txt' 2>/dev/null)\" = otro ]"
}
debe "6. con un comando en curso (sleep): ejecutar da 409; tecla C-c la libera y entonces ejecuta" t_ocupada

# ── 7. Teclas permitidas y captura ───────────────────────────────────────────
t_teclas_captura() {
  local r t
  for t in Enter C-c Up Down; do
    r="$(sh_op ag tecla "tecla=$t")"
    [ "$(cod "$r")" = 200 ] || { echo "tecla $t: $r"; return 1; }
  done
  for t in Escape C-z C-a Tab 1 "Enter;x" ""; do
    r="$(sh_op ag tecla "tecla=$t")"
    [ "$(cod "$r")" = 400 ] || { echo "tecla ajena '$t' debe dar 400: $r"; return 1; }
  done
  sh_op ag texto "texto=echo MARCA-VISIBLE-123" >/dev/null
  espera 15 "get /es/shell/ag | grep -q MARCA-VISIBLE-123" || { echo "la captura no muestra la salida"; return 1; }
  r="$(get /es/shell/ag)"
  [ "$(cod "$r")" = 200 ] && [ "$(hdr "$r" X-Shell)" = 1 ] || { echo "$r" | head -4; return 1; }
  # texto con comillas, $ y backticks llega literal
  sh_op ag texto "texto=echo '\$HOME \`x\` \"q\"' > $T/literal.txt" >/dev/null
  espera 15 "[ -s '$T/literal.txt' ]" || return 1
  [ "$(cat "$T/literal.txt")" = '$HOME `x` "q"' ]
}
debe "7. teclas: Enter, C-c, C-d, Up, Down permitidas y el resto 400; la captura muestra la salida; el texto llega literal" t_teclas_captura

# ── 8. Cerrar, salir de la shell y reabrir ───────────────────────────────────
t_ciclo() {
  local r
  r="$(sh_op 'ag@2' cerrar)"
  [ "$(cod "$r")" = 200 ] && [ "$(n_terms 'ag@2')" = 0 ] && [ "$(cab_shell 'ag@2' X-Shell)" = 0 ] || { echo "cerrar: $r / $(ventanas | tr '\n' ' ')"; return 1; }
  [ "$(n_terms ag)" = 1 ] || { echo "cerrar ag@2 cerro la de ag"; return 1; }
  r="$(sh_op 'ag@2' cerrar)"; [ "$(cod "$r")" != 500 ] || { echo "cerrar sin terminal: $r"; return 1; }
  [ "$(cod "$(sh_op 'ag@2' abrir)")" = 200 ] && espera 15 "abierta 'ag@2' && libre 'ag@2'" || { echo "reabrir"; return 1; }
  # si la shell termina (Ctrl+D), la terminal se da por cerrada
  [ "$(cod "$(sh_op 'ag@2' tecla tecla=C-d)")" = 200 ] || return 1
  espera 10 "[ \"\$(cab_shell 'ag@2' X-Shell)\" = 0 ] && [ \"\$(n_terms 'ag@2')\" = 0 ]" || { echo "al salir la shell, X-Shell=$(cab_shell 'ag@2' X-Shell)"; return 1; }
  [ "$(cod "$(sh_op 'ag@2' abrir)")" = 200 ] && [ "$(n_terms 'ag@2')" = 1 ]
}
debe "8. cerrar mata solo esa ventana; Ctrl+D cierra la terminal (X-Shell=0) y se puede reabrir" t_ciclo

# ── 9. Seguridad de las peticiones ───────────────────────────────────────────
t_403() {
  local v op antes
  antes="$(n_terms_todas)"
  for v in "--sin-token" "--token-malo" "--host evil.example:$P" "--origin http://evil.example"; do
    for op in "abrir" "cerrar" "tecla tecla=Enter" "texto texto=touch-$T/no403.txt" "ejecutar texto=touch-$T/no403.txt"; do
      [ "$(cod "$(acc en $v shell=ag op=$op)")" = 403 ] || { echo "op '$op' con $v no dio 403"; return 1; }
    done
  done
  [ ! -e "$T/no403.txt" ] && [ "$(n_terms_todas)" = "$antes" ] || { echo "una peticion rechazada hizo algo"; return 1; }
  [ "$(cod "$(get /es/shell/ag --host evil.example:$P)")" = 403 ] &&
  [ "$(cod "$(get /es/propuestos/ag --host evil.example:$P)")" = 403 ]
}
debe "9. POST de terminal sin token, token malo, Host u Origin ajeno: 403 y no hacen nada; los GET con Host ajeno tambien" t_403

# ── 10. Abrir donde no se debe ───────────────────────────────────────────────
t_abrir_invalido() {
  local rc
  t_abrir_invalido_; rc=$?
  # Se limpia siempre: los agentes de mentira no deben falsear las pruebas siguientes.
  rm -f "$E/fantasma.json" "$E/fuera.json" "$E/enlace.json" "$DIXI_TOWER_HOME/worktrees/enlace-fuera"
  return $rc
}
t_abrir_invalido_() {
  local r antes
  antes="$(n_terms_todas)"
  mkdir -p "$DIXI_TOWER_HOME/worktrees"
  ln -s "$T/p/ag" "$DIXI_TOWER_HOME/worktrees/enlace-fuera"
  py <<'PY' || return 1
import json, os
E, H, T = os.environ["E"], os.environ["DIXI_TOWER_HOME"], os.environ["T"]
base = json.load(open(E + "/ag.json"))
for nombre, wt in (("fantasma", H + "/worktrees/ag/no-existe"),
                   ("fuera", T + "/p/ag"),                          # existe pero esta fuera de worktrees/
                   ("enlace", H + "/worktrees/enlace-fuera")):      # esta bajo worktrees/ pero apunta fuera
    d = dict(base, agente=nombre, proyecto=nombre, worktree=wt)
    json.dump(d, open(f"{E}/{nombre}.json", "w"))
PY
  for a in fantasma fuera enlace; do
    r="$(sh_op "$a" abrir)"
    [ "$(cod "$r")" = 409 ] || { echo "$a: $r"; return 1; }
  done
  [ "$(cod "$(sh_op noexiste abrir)")" = 404 ] || { echo "agente desconocido debe dar 404"; return 1; }
  [ "$(cod "$(sh_op '../x' abrir)")" = 404 ] || { echo "nombre invalido debe dar 404"; return 1; }
  [ "$(cod "$(get /es/shell/noexiste)")" = 404 ] || { echo "GET shell de un agente desconocido debe dar 404"; return 1; }
  [ "$(n_terms_todas)" = "$antes" ] || { echo "se creo una ventana: $(ventanas | tr '\n' ' ')"; return 1; }
}
debe "10. abrir con worktree inexistente, fuera de worktrees/ o con enlace que escapa: 409 sin crear ventana; agente desconocido o nombre invalido: 404" t_abrir_invalido

# ── 11. La terminal no es un agente ──────────────────────────────────────────
t_no_es_agente() {
  local l s
  l="$(cuerpo_get "$(get /es/lista)")"
  printf '%s' "$l" | grep -q 'ag' || { echo "la lista no muestra los agentes"; return 1; }
  case "$l" in *"~ag"*) echo "la lista muestra ~ag"; return 1 ;; esac
  s="$(tm 60 "$DT" status 2>&1)"
  printf '%s' "$s" | grep -q '■ ag ' || { echo "status sin ag: $s"; return 1; }
  case "$s" in *"~"*) echo "status muestra una terminal: $s"; return 1 ;; esac
  [ "$(printf '%s\n' "$s" | grep -c '^■')" = 3 ] || { echo "status debe listar 3 agentes (ag, ag@2, el): $s"; return 1; }
  [ "$(ls "$E" | grep -c json)" = 3 ]
}
debe "11. ~ag no aparece en /lista ni en «dixi-tower status» ni crea estado de agente" t_no_es_agente

# ── 12. Ningun GET escribe ───────────────────────────────────────────────────
t_get_no_escribe() {
  local antes r
  antes="$(ventanas | sort | tr '\n' ' ')"
  for r in /es/shell/el /en/shell/el /es/propuestos/el /es/terminal/el /es/agente/el /es/lista; do
    [ "$(cod "$(get "$r")")" = 200 ] || { echo "$r no dio 200"; return 1; }
  done
  [ "$(cab_shell el X-Shell)" = 0 ] && [ "$(cab_shell el X-Shell-Libre)" = 0 ] || { echo "el: X-Shell/X-Shell-Libre deben ser 0 sin terminal"; return 1; }
  [ "$(ventanas | sort | tr '\n' ' ')" = "$antes" ]
}
debe "12. los GET de shell/propuestos/terminal no crean terminales ni ventanas (X-Shell=0 y X-Shell-Libre=0 sin terminal)" t_get_no_escribe

# ── 13. Detener conserva la terminal; reiniciar el panel tambien ─────────────
t_detener_y_reinicio() {
  local r
  r="$(acc en detener=true proyecto=ag)"
  [ "$(cod "$r")" = 200 ] || { echo "detener: $r"; return 1; }
  vivas | grep -qx ag && { echo "el agente sigue vivo"; return 1; }
  [ "$(n_terms ag)" = 1 ] && [ "$(cab_shell ag X-Shell)" = 1 ] || { echo "detener cerro la terminal"; return 1; }
  # terminal viva = sigue aceptando texto aunque el agente este detenido
  sh_op ag texto "texto=echo detenido > $T/detenido.txt" >/dev/null
  espera 15 "[ -s '$T/detenido.txt' ]" || { echo "la terminal no responde con el agente detenido"; return 1; }
  # matar y relanzar el panel: la terminal se redescubre por su opcion de ventana
  kill "$(cat "$T/panel.pid")" 2>/dev/null; sleep 0.5
  arranca_panel || { echo "el panel no volvio"; return 1; }
  espera 15 "[ \"\$(cab_shell ag X-Shell)\" = 1 ]" || { echo "tras reiniciar el panel X-Shell=$(cab_shell ag X-Shell)"; return 1; }
  [ "$(n_terms ag)" = 1 ] && [ "$(n_terms 'ag@2')" = 1 ] || { echo "ventanas: $(ventanas | tr '\n' ' ')"; return 1; }
  [ "$(cod "$(sh_op ag abrir)")" = 200 ] && [ "$(n_terms ag)" = 1 ]
}
debe "13. detener el agente no cierra su terminal; reiniciar el panel la conserva (X-Shell=1) y abrir la reutiliza" t_detener_y_reinicio

# ── 14. Abrir con el agente detenido; eliminar cierra la terminal ────────────
t_eliminar() {
  local r w
  w="$(wt el)"
  r="$(acc en detener=true proyecto=el)"
  [ "$(cod "$r")" = 200 ] && ! vivas | grep -qx el || { echo "detener el: $r"; return 1; }
  r="$(sh_op el abrir)"
  [ "$(cod "$r")" = 200 ] && [ "$(n_terms el)" = 1 ] && [ "$(nombre_term el)" = "~el" ] || { echo "abrir con el agente detenido: $r"; return 1; }
  [ -d "$w" ] || return 1
  r="$(acc en eliminar=true proyecto=el)"
  [ "$(cod "$r")" = 200 ] || { echo "eliminar: $r"; return 1; }
  [ "$(n_terms el)" = 0 ] && [ ! -d "$w" ] && [ ! -e "$E/el.json" ] || { echo "ventanas: $(ventanas | tr '\n' ' ') / worktree: $([ -d "$w" ] && echo existe)"; return 1; }
  [ "$(n_terms ag)" = 1 ] && [ "$(n_terms 'ag@2')" = 1 ] || { echo "eliminar el cerro terminales de otros"; return 1; }
  [ "$(cab_shell el X-Shell 2>/dev/null)" != 1 ]
}
debe "14. abrir funciona con el agente detenido; eliminar el agente cierra su terminal y quita el worktree sin tocar las de otros" t_eliminar

echo
if [ "$fallos" -eq 0 ]; then echo "Todo paso ($aciertos ok)."; else echo "$fallos prueba(s) fallaron, $aciertos ok."; fi
[ "$fallos" -eq 0 ]
