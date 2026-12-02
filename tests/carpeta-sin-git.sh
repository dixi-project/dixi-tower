#!/usr/bin/env bash
# Pruebas de lanzar un agente en una carpeta sin git: la torre inicia git (con
# consentimiento explicito), hace el commit inicial y sigue el flujo normal.
#
# Como tests/configuracion.sh: todo ocurre en una carpeta temporal, con motores
# falsos (no abre ninguna sesion de modelo), una sesion tmux propia y un panel
# propio en un puerto libre. Git queda aislado de la configuracion real:
# GIT_CONFIG_GLOBAL apunta a un archivo temporal y GIT_CONFIG_NOSYSTEM=1.
#
#   tests/carpeta-sin-git.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Con DIXI_TOWER_BIN y DIXI_TOWER_SRC se prueba una instalacion en vez del repositorio.
DT="${DIXI_TOWER_BIN:-$AQUI/dixi-tower}"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-singit.XXXXXX")"
T="$(cd "$T" && pwd -P)"     # ruta fisica: las comparaciones no dependen de /var -> /private/var
export T SRC AQUI
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" DIXI_TOWER_SESSION="dixi-tower-singit-$$"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES \
      GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR EMAIL \
      GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
export PATH="$T/bin:$PATH" LANG=en_US.UTF-8
fallos=0 aciertos=0 PANEL_PID=""
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 6 | cut -c1-240 | sed 's/^/         | /'; fi
  return 0
}
# Servidor tmux propio (TMUX_TMPDIR, en una ruta corta por el límite de sockets de macOS): las
# ventanas heredan el entorno del servidor, y con el del usuario correrían su `claude` real.
TM_DIR="$(mktemp -d /tmp/dtt.XXXXXX)"; export TMUX_TMPDIR="$TM_DIR"; unset TMUX TMUX_PANE
limpiar() {
  [ -n "$PANEL_PID" ] && kill "$PANEL_PID" 2>/dev/null
  tmux kill-server 2>/dev/null
  chmod -R u+rwx "$T" 2>/dev/null
  rm -rf "$T" "$TM_DIR"
}
trap limpiar EXIT

E="$DIXI_TOWER_HOME/estado"; R="$DIXI_TOWER_HOME/run"; REG="$DIXI_TOWER_HOME/proyectos.json"
export E R REG
mkdir -p "$T/bin" "$T/casa" "$T/p" "$DIXI_TOWER_HOME/dentro" "$T/aux"
for motor in claude codex; do printf '#!/usr/bin/env bash\n[ "${1:-}" = --version ] && { echo "%s fake"; exit 0; }\necho "$0 $*" > "%s/ultimo-%s.txt"\nsleep 300\n' "$motor" "$T" "$motor" > "$T/bin/$motor"; chmod +x "$T/bin/$motor"; done
echo "Fix the README" > "$T/encargo.txt"

# Configuracion de git de prueba (sustituye a la global y a la del sistema).
gc_ident() { printf '[user]\n\tname = Prueba\n\temail = prueba@example.com\n' > "$GIT_CONFIG_GLOBAL"; }
gc_vacio() { : > "$GIT_CONFIG_GLOBAL"; }
gc_rama()  { printf '[user]\n\tname = Prueba\n\temail = prueba@example.com\n[init]\n\tdefaultBranch = trunk\n' > "$GIT_CONFIG_GLOBAL"; }
gc_gpg()   { printf '[user]\n\tname = Prueba\n\temail = prueba@example.com\n[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = false\n' > "$GIT_CONFIG_GLOBAL"; }
gc_ident
repo() { (cd "$1" && git init -q -b main . && git add -A && git commit -q -m init); }

py()     { (cd "$SRC" && python3 -B -); }
vivas()  { tmux list-windows -t "=$DIXI_TOWER_SESSION" -F '#W' 2>/dev/null; }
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

# acc PUERTO ya viene fijado en acc(): acc IDIOMA [--sin-token|--token-malo|--host H|--origin O] clave=valor...
# Imprime el codigo HTTP y, en las lineas siguientes, el cuerpo. true/false se envian como booleanos.
cat > "$T/aux/acc.py" <<'PY'
import http.client, json, os, sys
puerto, idioma, resto = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
cab = {"X-Idioma": idioma, "Content-Type": "application/json", "Origin": f"http://127.0.0.1:{puerto}"}
try:
    cab["X-Panel-Token"] = open(os.environ["DIXI_TOWER_HOME"] + "/panel.token").read().strip()
except OSError:
    cab["X-Panel-Token"] = ""
cuerpo = {}
i = 0
while i < len(resto):
    a = resto[i]
    if a == "--sin-token": cab.pop("X-Panel-Token")
    elif a == "--token-malo": cab["X-Panel-Token"] = "mal"
    elif a == "--host": cab["Host"] = resto[i + 1]; i += 1
    elif a == "--origin": cab["Origin"] = resto[i + 1]; i += 1
    else:
        k, v = a.split("=", 1)
        cuerpo[k] = True if v == "true" else False if v == "false" else v
    i += 1
c = http.client.HTTPConnection("127.0.0.1", puerto, timeout=120)
c.request("POST", "/api/accion", json.dumps(cuerpo).encode(), cab)
r = c.getresponse()
print(r.status)
print(r.read().decode())
PY
# Comprueba si un archivo contiene (o no) un mensaje del catalogo: contiene.py ARCHIVO CLAVE IDIOMA SI|NO
cat > "$T/aux/contiene.py" <<'PY'
import os, sys
sys.path.insert(0, os.environ["SRC"])
import mensajes
archivo, clave, idioma, quiere = sys.argv[1:5]
hay = mensajes.t(clave, idioma) in open(archivo, encoding="utf-8").read()
sys.exit(0 if hay == (quiere == "SI") else 1)
PY
lanza() { acc "$1" lanzar=true tarea=libre "instruccion=Fix the README" "${@:2}"; }
cod()  { printf '%s\n' "$1" | head -1; }
cuerpo() { printf '%s\n' "$1" | tail -n +2; }
msg() { (cd "$SRC" && python3 -B -c 'import sys, mensajes; print(mensajes.t(sys.argv[1], sys.argv[2]))' "$1" "$2"); }
sin_git() { [ ! -e "$1/.git" ]; }
commits() { git -C "$1" rev-list --count --all 2>/dev/null; }

# Panel real en un puerto libre, con la misma carpeta de datos temporal.
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
acc() { python3 "$T/aux/acc.py" "$P" "$@"; }
python3 -B "$SRC/panel.py" "$P" >"$T/panel.log" 2>&1 &
PANEL_PID=$!
for _ in $(seq 1 40); do curl -s -m 1 "http://127.0.0.1:$P/es/lista" >/dev/null 2>&1 && break; sleep 0.25; done
curl -s -m 2 "http://127.0.0.1:$P/es/lista" >/dev/null 2>&1 || echo "  (el panel de prueba no arranco: $(tail -n 2 "$T/panel.log" | tr '\n' ' '))"

# Casos de guardas (3 y 4), compartidos por el panel y por registro.py:
#   guardas.py http PUERTO | guardas.py registro
cat > "$T/aux/guardas.py" <<'PY'
import json, os, subprocess, sys
sys.path.insert(0, os.environ["SRC"])
import mensajes
T, H, SRC = os.environ["T"], os.environ["DIXI_TOWER_HOME"], os.environ["SRC"]
HOME_ = os.environ["HOME"]
modo = sys.argv[1]
base = f"{T}/p/g-{modo}"
os.makedirs(base)
def git(*a, cwd):
    subprocess.run(["git", *a], cwd=cwd, check=True, capture_output=True)
def mkrepo(d):
    os.makedirs(d); git("init", "-q", "-b", "main", ".", cwd=d); git("commit", "-q", "--allow-empty", "-m", "x", cwd=d)
repo_s = base + "/repo"; mkrepo(repo_s); os.makedirs(repo_s + "/sub")
contiene = base + "/contiene"; os.makedirs(contiene); mkrepo(contiene + "/hijo")
proys = base + "/proys"; os.makedirs(proys + "/x"); open(proys + "/x/a.txt", "w").close()
grande = base + "/grande"; os.makedirs(grande)
for n in range(5001):
    open(f"{grande}/f{n}.txt", "w").close()
archivo = base + "/archivo.txt"; open(archivo, "w").close()
enlace = base + "/enlace-datos"; os.symlink(H, enlace)
ro = base + "/ro"; os.makedirs(ro); os.chmod(ro, 0o555)
casos = [
    ("HOME en si", "p_ruta_casa", HOME_, {}, None),
    ("/", "p_ruta_sistema", "/", {}, None),
    ("/usr", "p_ruta_sistema", "/usr", {}, None),
    ("/etc", "p_ruta_sistema", "/etc", {}, None),
    ("/usr/bin", "p_ruta_sistema", "/usr/bin", {}, None),
    ("carpeta de datos", "p_ruta_en_datos", H, {}, None),
    ("dentro de la carpeta de datos", "p_ruta_en_datos", H + "/dentro", {}, None),
    ("enlace hacia la carpeta de datos", "p_ruta_en_datos", enlace, {}, None),
    ("ancestro de la carpeta de datos", "p_ruta_contiene_datos", T, {}, None),
    ("relativa", "p_ruta_invalida", "p/relativa", {}, None),
    ("-x", "p_ruta_invalida", "-x", {}, None),
    ("con salto de linea", "p_ruta_invalida", base + "/con\nsalto", {}, None),
    ("inexistente", "p_ruta_no_existe", base + "/no-existe", {}, None),
    ("un archivo", "p_ruta_no_existe", archivo, {}, None),
    ("subcarpeta de repo", "p_ruta_subcarpeta", repo_s + "/sub", {"raiz": repo_s}, None),
    ("contiene un repo", "p_ruta_contiene_repos", contiene, {}, None),
    ("carpeta de proyectos configurada", "p_ruta_carpeta_proyectos", proys, {}, {"carpeta_proyectos": proys}),
    ("sin escritura", "p_ruta_sin_escritura", ro, {}, None),
    ("mas de 5000 archivos", "p_ruta_grande", grande, {"n": 5000}, None),
]
def foto():
    ls = sorted(os.path.join(d, n) for d, ds, fs in os.walk(H) for n in ds + fs)
    return ls, open(REG).read() if os.path.exists(REG) else ""
REG = os.environ["REG"]
controladas = [HOME_, T, H, H + "/dentro", base, repo_s + "/sub", contiene, proys, grande, ro]
fallos = []
def verificar(nombre, clave, ruta, vals, cfg, idioma):
    if cfg is not None:
        json.dump(cfg, open(H + "/config.json", "w"))
    antes = foto()
    esperado = mensajes.t(clave, idioma, **vals)
    if modo == "http":
        import http.client
        puerto = int(sys.argv[2])
        cab = {"X-Idioma": idioma, "Content-Type": "application/json", "Origin": f"http://127.0.0.1:{puerto}",
               "X-Panel-Token": open(H + "/panel.token").read().strip()}
        c = http.client.HTTPConnection("127.0.0.1", puerto, timeout=60)
        c.request("POST", "/api/accion", json.dumps({"lanzar": True, "ruta": ruta, "tarea": "libre",
                  "instruccion": "Fix the README", "iniciar_git": True}).encode(), cab)
        r = c.getresponse(); cuerpo = r.read().decode()
        if r.status != 400: fallos.append(f"[{idioma}] {nombre}: codigo {r.status} ({cuerpo[:80]})")
        elif cuerpo != esperado: fallos.append(f"[{idioma}] {nombre}: mensaje {cuerpo!r}, esperado {esperado!r}")
        if cuerpo == mensajes.t("p_proyecto_invalido", idioma): fallos.append(f"[{idioma}] {nombre}: dio p_proyecto_invalido")
    else:
        r = subprocess.run([sys.executable, "-B", SRC + "/registro.py", REG, "--ruta", ruta, H, "--iniciar-git"],
                           capture_output=True, text=True, timeout=60, cwd=SRC)
        if r.returncode == 0: fallos.append(f"{nombre}: registro.py salio con 0")
        elif esperado not in r.stderr: fallos.append(f"{nombre}: stderr {r.stderr[:120]!r}, esperado {esperado!r}")
    if foto() != antes: fallos.append(f"[{idioma}] {nombre}: creo algo en la carpeta de datos")
    for d in controladas:
        if os.path.lexists(d + "/.git"): fallos.append(f"[{idioma}] {nombre}: aparecio {d}/.git")
    if cfg is not None:
        os.remove(H + "/config.json")
for nombre, clave, ruta, vals, cfg in casos:
    if clave == "p_ruta_sin_escritura" and os.geteuid() == 0:
        print("  (se omite sin escritura: se ejecuta como root)"); continue
    for idioma in (("es", "en") if modo == "http" else ("en",)):
        verificar(nombre, clave, ruta, vals, cfg, idioma)
os.chmod(ro, 0o755)
print("\n".join(fallos))
sys.exit(1 if fallos else 0)
PY

echo "Carpeta sin git"
t_vacia() {
  local r d="$T/p/vacia"
  mkdir -p "$d"
  r="$(lanza en ruta="$d" iniciar_git=true)"
  [ "$(cod "$r")" = 200 ] && [ "$(cuerpo "$r")" = vacia ] || { echo "$r"; return 1; }
  [ -d "$d/.git" ] && [ "$(commits "$d")" = 1 ] && [ "$(git -C "$d" symbolic-ref --short HEAD)" = main ] || { echo "no hay 1 commit en main"; return 1; }
  vivas | grep -qx vacia || { echo "sin ventana"; return 1; }
  py <<'PY' || return 1
import json, os
T, H, E = os.environ["T"], os.environ["DIXI_TOWER_HOME"], os.environ["E"]
reg = json.load(open(H + "/proyectos.json"))
assert os.path.realpath(reg["vacia"]["repo"]) == T + "/p/vacia", reg
assert reg["vacia"]["base"] == "main", reg
wt = json.load(open(E + "/vacia.json"))["worktree"]
assert wt.startswith(H + "/worktrees/vacia/") and os.path.isdir(wt), wt
PY
  # init.defaultBranch del usuario
  gc_rama; mkdir -p "$T/p/trunk"
  r="$(lanza en ruta="$T/p/trunk" iniciar_git=true)"; gc_ident
  [ "$(cod "$r")" = 200 ] && [ "$(git -C "$T/p/trunk" symbolic-ref --short HEAD)" = trunk ] && [ "$(commits "$T/p/trunk")" = 1 ] || { echo "$r"; return 1; }
}
debe "1. carpeta vacia con iniciar_git: 1 commit en main (o init.defaultBranch), registro, worktree y ventana" t_vacia

t_archivos() {
  local d="$T/p/archivos" r wt
  mkdir -p "$d/src" "$d/node_modules" "$d/.venv/bin"
  echo "# hola" > "$d/README.md"; echo "print(1)" > "$d/src/a.py"; echo "x" > "$d/secreto.txt"
  echo "token" > "$d/.env"; echo "token" > "$d/.env.local"; echo "k" > "$d/k.pem"; echo "k" > "$d/id_rsa"
  echo "m" > "$d/node_modules/m.js"; echo "v" > "$d/.venv/bin/x"; echo "secreto.txt" > "$d/.gitignore"
  r="$(lanza en ruta="$d" iniciar_git=true)"
  [ "$(cod "$r")" = 200 ] || { echo "$r"; return 1; }
  [ "$(commits "$d")" = 1 ] || { echo "no hay 1 commit"; return 1; }
  [ "$(git -C "$d" ls-tree -r --name-only HEAD | sort | tr '\n' ' ')" = ".gitignore README.md src/a.py " ] ||
    { echo "arbol: $(git -C "$d" ls-tree -r --name-only HEAD | tr '\n' ' ')"; return 1; }
  [ -z "$(git -C "$d" status --porcelain)" ] || { echo "status no esta limpio: $(git -C "$d" status --porcelain)"; return 1; }
  wt="$(python3 -c "import json,os; print(json.load(open(os.environ['E']+'/archivos.json'))['worktree'])")"
  [ -f "$wt/README.md" ] && [ -f "$wt/src/a.py" ] && [ ! -e "$wt/.env" ] && [ ! -e "$wt/k.pem" ]
}
debe "2. carpeta con archivos: el commit tiene los no ignorados (sin .env, *.pem, ignorados), el worktree los ve y status queda limpio" t_archivos

foto_datos() { (cd "$DIXI_TOWER_HOME" && find . -print | sort; cat proyectos.json 2>/dev/null) | cksum; }
t_sin_opcion() {
  local d="$T/p/sin-opcion" i r antes
  mkdir -p "$d"; echo hola > "$d/a.txt"
  antes="$(foto_datos)"
  for i in es en; do
    for extra in "" "iniciar_git=false" "iniciar_git=si" "iniciar_git=1"; do
      if [ -n "$extra" ]; then r="$(lanza "$i" ruta="$d" "$extra")"; else r="$(lanza "$i" ruta="$d")"; fi
      [ "$(cod "$r")" = 400 ] || { echo "[$i $extra] codigo $(cod "$r")"; return 1; }
      [ "$(cuerpo "$r")" = "$(msg p_ruta_sin_git "$i")" ] || { echo "[$i $extra] mensaje: $(cuerpo "$r")"; return 1; }
    done
  done
  sin_git "$d" && [ "$(foto_datos)" = "$antes" ]
}
debe "3. sin iniciar_git (ausente, false o no booleano): 400 p_ruta_sin_git (es/en), sin .git y sin tocar la carpeta de datos" t_sin_opcion

t_guardas_http() { (cd "$SRC" && python3 -B "$T/aux/guardas.py" http "$P"); }
debe "4. guardas por el panel, con iniciar_git:true, en es y en: 400 con su mensaje y sin crear nada" t_guardas_http
t_guardas_registro() { (cd "$SRC" && python3 -B "$T/aux/guardas.py" registro); }
debe "5. las mismas guardas por registro.py --ruta --iniciar-git: salida != 0, su mensaje y sin crear nada" t_guardas_registro

t_cli() {
  local d="$T/p/cli-no" en es
  mkdir -p "$d"; echo hola > "$d/a.txt"
  en="$(tm 120 "$DT" launch "$d" free --instruction "$T/encargo.txt" 2>&1)" && { echo "launch sin opcion salio con 0"; return 1; }
  es="$(LANG=es_MX.UTF-8 tm 120 "$DT" lanzar "$d" libre --instruccion "$T/encargo.txt" 2>&1)" && { echo "lanzar sin opcion salio con 0"; return 1; }
  printf '%s' "$en" | grep -q -- '--init-git' && ! printf '%s' "$en" | grep -q -- '--iniciar-git' || { echo "en: $en"; return 1; }
  printf '%s' "$es" | grep -q -- '--iniciar-git' && ! printf '%s' "$es" | grep -q -- '--init-git' || { echo "es: $es"; return 1; }
  sin_git "$d" && [ ! -e "$E/cli-no.json" ] || { echo "creo algo sin consentimiento"; return 1; }
  tm 120 "$DT" launch "$d" free --instruction "$T/encargo.txt" --init-git >/dev/null 2>&1 || { echo "con --init-git fallo"; return 1; }
  vivas | grep -qx cli-no && [ "$(commits "$d")" = 1 ] || { echo "sin ventana o sin 1 commit"; return 1; }
  mkdir -p "$T/p/cli-es"; echo hola > "$T/p/cli-es/a.txt"
  LANG=es_MX.UTF-8 tm 120 "$DT" lanzar "$T/p/cli-es" libre --instruccion "$T/encargo.txt" --iniciar-git >/dev/null 2>&1 || { echo "con --iniciar-git fallo"; return 1; }
  vivas | grep -qx cli-es && [ "$(commits "$T/p/cli-es")" = 1 ]
}
debe "6. CLI: sin opcion falla nombrando --init-git (en) / --iniciar-git (es) y no crea nada; con la opcion funciona" t_cli

t_identidad() {
  local d="$T/p/sinid" c="$T/p/conid" r
  mkdir -p "$d" "$c"
  gc_vacio
  r="$(lanza en ruta="$d" iniciar_git=true)"
  [ "$(cod "$r")" = 200 ] || { gc_ident; echo "$r"; return 1; }
  [ "$(git -C "$d" log -1 --format='%an|%ae|%cn|%ce')" = "Dixi Tower|dixi-tower@example.invalid|Dixi Tower|dixi-tower@example.invalid" ] ||
    { gc_ident; echo "autor: $(git -C "$d" log -1 --format='%an|%ae|%cn|%ce')"; return 1; }
  [ ! -s "$GIT_CONFIG_GLOBAL" ] && [ ! -e "$HOME/.gitconfig" ] || { gc_ident; echo "toco la configuracion global"; return 1; }
  [ -z "$(git -C "$d" config --local --get user.name)$(git -C "$d" config --local --get user.email)" ] || { gc_ident; echo "dejo identidad en el repo"; return 1; }
  gc_ident
  cp "$GIT_CONFIG_GLOBAL" "$T/gitconfig.antes"
  r="$(lanza en ruta="$c" iniciar_git=true)"
  [ "$(cod "$r")" = 200 ] && [ "$(git -C "$c" log -1 --format='%an|%ae')" = "Prueba|prueba@example.com" ] &&
  cmp -s "$GIT_CONFIG_GLOBAL" "$T/gitconfig.antes"
}
debe "7. sin identidad el autor es Dixi Tower <dixi-tower@example.invalid> sin tocar config; con identidad, la del usuario" t_identidad

t_rollback() {
  local d="$T/p/gpg" r
  mkdir -p "$d"; echo hola > "$d/README.md"
  gc_gpg
  r="$(lanza en ruta="$d" iniciar_git=true)"
  gc_ident
  [ "$(cod "$r")" = 409 ] && [ -n "$(cuerpo "$r")" ] || { echo "$r"; return 1; }
  sin_git "$d" && [ -f "$d/README.md" ] && [ ! -e "$E/gpg.json" ] || { echo "no deshizo el git init o toco los archivos"; return 1; }
  python3 -c "import json,os; assert 'gpg' not in json.load(open(os.environ['REG']))" 2>/dev/null
}
debe "8. si falla el commit (gpg roto): 409 con motivo, sin .git, archivos intactos y sin registro" t_rollback

t_relanzar() {
  local d="$T/p/vacia" r a b ra rb p="$T/p/par"
  r="$(lanza en ruta="$d" iniciar_git=true)"
  [ "$(cod "$r")" = 200 ] && [ "$(cuerpo "$r")" = "vacia@2" ] && [ "$(commits "$d")" = 1 ] || { echo "$r / commits: $(commits "$d")"; return 1; }
  r="$(lanza en ruta="$d")"
  [ "$(cod "$r")" = 200 ] && [ "$(commits "$d")" = 1 ] || { echo "sin iniciar_git: $r"; return 1; }
  mkdir -p "$p"; echo hola > "$p/a.txt"
  tm 120 "$DT" launch "$p" free --instruction "$T/encargo.txt" --init-git >/dev/null 2>&1 & a=$!
  tm 120 "$DT" launch "$p" free --instruction "$T/encargo.txt" --init-git >/dev/null 2>&1 & b=$!
  wait "$a"; ra=$?; wait "$b"; rb=$?
  { [ "$ra" = 0 ] || [ "$rb" = 0 ]; } || { echo "ambos fallaron ($ra, $rb)"; return 1; }
  [ -d "$p/.git" ] && [ "$(git -C "$p" rev-list --branches --count)" = 1 ] || { echo "commits: $(git -C "$p" rev-list --branches --count 2>&1)"; return 1; }
}
debe "9. relanzar en carpeta ya iniciada: vacia@2 sin commit nuevo; dos launch --init-git a la vez: un solo commit" t_relanzar

t_prompt() {
  local con="$T/p/conremoto" es="$T/p/sinremoto-es"
  python3 "$T/aux/contiene.py" "$R/vacia.prompt.txt" encargo_sin_remoto en SI || { echo "sin remoto: falta la linea en vacia.prompt.txt"; return 1; }
  mkdir -p "$con" "$es" "$T/p/remoto.git"; echo hola > "$con/README.md"; echo hola > "$es/README.md"
  git init -q --bare "$T/p/remoto.git"
  repo "$con"; repo "$es"
  git -C "$con" remote add origin "$T/p/remoto.git" && git -C "$con" push -q origin main || return 1
  tm 120 "$DT" launch "$con" free --instruction "$T/encargo.txt" >/dev/null 2>&1 || { echo "launch con remoto fallo"; return 1; }
  grep -q 'You are already on branch' "$R/conremoto.prompt.txt" || { echo "falta encargo_rama"; return 1; }
  python3 "$T/aux/contiene.py" "$R/conremoto.prompt.txt" encargo_sin_remoto en NO || { echo "con remoto no debe llevar la linea"; return 1; }
  DIXI_TOWER_LANG=es tm 120 "$DT" lanzar "$es" libre --instruccion "$T/encargo.txt" >/dev/null 2>&1 || { echo "launch es fallo"; return 1; }
  python3 "$T/aux/contiene.py" "$R/sinremoto-es.prompt.txt" encargo_sin_remoto es SI || { echo "es: falta la linea"; return 1; }
  [ "$(msg encargo_sin_remoto es)" != "$(msg encargo_sin_remoto en)" ] || return 1
  # reglas del agente (las del repositorio y las que se le entregan), con la clausula generica
  grep -q 'git remote' "$SRC/worker-prompt.md" && grep -q 'git remote' "$SRC/worker-prompt.en.md" &&
  grep -q 'Un encargo, una rama, una entrega' "$SRC/worker-prompt.md" && ! grep -q 'Un encargo, una rama, un pull request' "$SRC/worker-prompt.md" &&
  ! grep -q 'One task, one branch, one pull request' "$SRC/worker-prompt.en.md" &&
  grep -q 'You are a Dixi Tower' "$SRC/worker-prompt.en.md" || { echo "reglas sin la clausula de repositorio sin remoto"; return 1; }
  grep -q 'git remote' "$R/vacia.reglas.md" || { echo "las reglas entregadas no la llevan"; return 1; }
}
debe "10. el prompt lleva encargo_sin_remoto solo sin remoto (en y es); las reglas es/en traen la clausula" t_prompt

t_revisar() {
  local r d="$T/p/rev-vacio" s="$T/p/rev-git" g="$T/p/rev-repo"
  mkdir -p "$s/sub" "$g/tasks" "$d"; echo a > "$s/a.txt"; echo b > "$s/b.txt"; echo c > "$s/sub/c.txt"
  printf -- '- [ ] **Tarea revisada** _(P1)_ <!-- st:cccccc000001 -->\n' > "$g/tasks/TASKS.md"; repo "$g"
  r="$(acc en revisar_ruta=true ruta="$g")"
  [ "$(cod "$r")" = 200 ] && cuerpo "$r" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["git"] is True and "cccccc000001" in d["opciones"] and "libre" in d["opciones"], d
' || { echo "repo: $r"; return 1; }
  r="$(acc es revisar_ruta=true ruta="$s")"
  [ "$(cod "$r")" = 200 ] && cuerpo "$r" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["git"] is False and d["archivos"] == 3, d
assert d["opciones"].count("<option") == 1 and "value=\"libre\"" in d["opciones"], d
' || { echo "sin git: $r"; return 1; }
  r="$(acc en revisar_ruta=true ruta="$d")"
  [ "$(cod "$r")" = 200 ] && cuerpo "$r" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["git"] is False and d["archivos"] == 0, d
' || { echo "vacia: $r"; return 1; }
  for i in es en; do
    r="$(acc "$i" revisar_ruta=true ruta="relativa/x")"
    [ "$(cod "$r")" = 400 ] && [ "$(cuerpo "$r")" = "$(msg p_ruta_invalida "$i")" ] || { echo "[$i] invalida: $r"; return 1; }
    r="$(acc "$i" revisar_ruta=true ruta="/usr")"
    [ "$(cod "$r")" = 400 ] && [ "$(cuerpo "$r")" = "$(msg p_ruta_sistema "$i")" ] || { echo "[$i] sistema: $r"; return 1; }
  done
  sin_git "$s" && sin_git "$d"
}
debe "11. revisar_ruta: git:true con tareas en un repo; git:false con archivos y solo «libre» sin git; 400 con su mensaje si es invalida" t_revisar

t_403() {
  local d="$T/p/h403" v
  mkdir -p "$d"
  for v in "--sin-token" "--token-malo" "--host evil.example:$P" "--origin http://evil.example"; do
    [ "$(cod "$(acc en $v revisar_ruta=true ruta="$d")")" = 403 ] || { echo "revisar_ruta con $v no dio 403"; return 1; }
    [ "$(cod "$(acc en $v lanzar=true tarea=libre instruccion=x ruta="$d" iniciar_git=true)")" = 403 ] || { echo "lanzar con $v no dio 403"; return 1; }
  done
  sin_git "$d" && [ ! -e "$E/h403.json" ]
}
debe "12. revisar_ruta y lanzar+iniciar_git: sin token, token malo, Host u Origin ajeno dan 403 y no crean .git" t_403

t_pagina() {
  py <<'PY'
import html, json, re, panel, mensajes
for i in ("es", "en"):
    h = panel.pagina(i)
    m = re.search(r'<p id="n-aviso-git"([^>]*)>', h)
    assert m, f"[{i}] no existe <p id=n-aviso-git>"
    a = html.unescape(m.group(1))
    assert 'role="status"' in a and re.search(r"\bhidden\b", a), (i, a)
    for k, at in (("n_aviso_git_vacia", "data-vacia"), ("n_aviso_git_archivos", "data-archivos")):
        assert panel.CAT[i][k] and f'{at}="{panel.CAT[i][k]}"' in a, (i, k, a)
    assert "revisar_ruta" in h and "iniciar_git" in h, f"[{i}] el JS no usa revisar_ruta/iniciar_git"
es = json.load(open("locales/es.json", encoding="utf-8")); en = json.load(open("locales/en.json", encoding="utf-8"))
assert set(es) == set(en), sorted(set(es) ^ set(en))
for k in ("n_aviso_git_vacia", "n_aviso_git_archivos", "carpeta_modo_ninguna", "n_otra_ruta", "n_ruta_label", "n_ruta_ayuda", "n_sin_carpeta"):
    assert es[k] and en[k] and es[k] != en[k], k
claves = ["encargo_sin_remoto", "commit_inicial", "ruta_sin_git_cli", "p_ruta_sin_git", "p_ruta_no_existe", "p_ruta_casa",
          "p_ruta_sistema", "p_ruta_contiene_datos", "p_ruta_subcarpeta", "p_ruta_contiene_repos", "p_ruta_carpeta_proyectos",
          "p_ruta_sin_escritura", "p_ruta_grande", "p_git_init_fallo", "p_ruta_invalida", "p_ruta_en_datos"]
textos = {}
for k in claves:
    e_, n_ = mensajes.CATALOGO[k]
    assert e_ and n_ and e_ != n_, k
    for t in (e_, n_):
        assert t not in textos, (k, textos.get(t))
        textos[t] = k
assert "--init-git" in mensajes.CATALOGO["ruta_sin_git_cli"][1] and "--iniciar-git" in mensajes.CATALOGO["ruta_sin_git_cli"][0]
assert "{raiz}" in mensajes.CATALOGO["p_ruta_subcarpeta"][0] and "{n}" in mensajes.CATALOGO["p_ruta_grande"][1]
PY
}
debe "13. la pagina es/en trae n-aviso-git (oculto, role=status, textos del catalogo) y los catalogos tienen las claves nuevas" t_pagina

echo
if [ "$fallos" -eq 0 ]; then echo "Todo paso ($aciertos ok)."; else echo "$fallos prueba(s) fallaron, $aciertos ok."; fi
[ "$fallos" -eq 0 ]
