#!/usr/bin/env bash
# Pruebas de robustez de auto-continuar (src/dixi_tower/auto.py y hooks/estado-hook.py):
#   C1 la notificacion «waiting for your input» no cancela la gracia
#   C2 si el pegado falla no se pulsa Enter
#   C3 la espera se cuenta desde el fin de turno aunque la pasada tenga un ahora anterior
#   M1 rotacion del registro, M2 caracteres de control, M3 textos de la insignia en los catalogos,
#   M5 resumen ante JSON corrupto, pantallas de menu numerado que bloquean.
# Todo en carpeta temporal, con un servidor de tmux propio. Compatible con bash 3.2.
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-robustez.XXXXXX")"; T="$(cd "$T" && pwd -P)"
TM_DIR="$(mktemp -d /tmp/dtr.XXXXXX)"
export T TM_DIR
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-rob-$$"
export TMUX_TMPDIR="$TM_DIR" SHELL=/bin/bash DIXI_TOWER_NOTIFY=0
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1 LANG=en_US.UTF-8
unset TMUX TMUX_PANE DIXI_AGENTES_HOME DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO DIXI_TOWER_AUTO_ESPERA DIXI_TOWER_LANG LC_ALL
trap 'tmux kill-server 2>/dev/null; chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T" "$TM_DIR"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/datos/auto" "$T/datos/uso" "$T/aux" "$T/bin" "$T/wt"
printf '[user]\n\tname = P\n\temail = p@example.com\n' > "$GIT_CONFIG_GLOBAL"
REAL_TMUX="$(command -v tmux)"; export REAL_TMUX

cat > "$T/aux/motor.sh" <<'EOF'
#!/usr/bin/env bash
stty -echo -icanon -icrnl 2>/dev/null
: > "$T/recibido-$1.bin"
cat <&0 >> "$T/recibido-$1.bin" &
printf '⏺ Listo el paso 1.\n\n──────────\n❯\xc2\xa0\n──────────\n  ? for shortcuts\n'
while :; do sleep 1; done
EOF
# Sustituto de tmux en PATH: registra los argumentos (y lo que entra por load-buffer) y delega.
cat > "$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$T/tmux.log"
if [ "${1:-}" = load-buffer ]; then tee "$T/cargado.bin" | "$REAL_TMUX" "$@"; else exec "$REAL_TMUX" "$@"; fi
EOF
chmod +x "$T/bin/tmux"
"$REAL_TMUX" new-session -d -s "$DIXI_TOWER_SESSION" -n base -x 200 -y 50 "sleep 3000"

cat > "$T/aux/py.py" <<'PY'
import json, os, subprocess, sys, time
SRC, H, T = os.environ["SRC"], os.environ["DIXI_TOWER_HOME"], os.environ["T"]
sys.path.insert(0, SRC)
sys.path.insert(1, os.path.join(SRC, "hooks"))
import auto  # noqa: E402


def ruta(ag): return os.path.join(H, "estado", ag + ".json")
def leer(ag): return json.load(open(ruta(ag)))
def guardar(ag, d): json.dump(d, open(ruta(ag), "w"))


def estado(ag, fts_delta=0.0, espera=45):
    wt = os.path.join(T, "wt", ag)
    if not os.path.isdir(wt):
        os.makedirs(wt)
        subprocess.run(["git", "-C", wt, "init", "-q", "-b", "main", "."], check=True)
    now = time.time()
    guardar(ag, {"agente": ag, "proyecto": ag, "estado": "en_pausa", "worktree": wt, "actualizado": now, "idioma": "es",
                 "config": {"motor": "claude", "auto_continuar": {"activo": True, "max": 3, "espera": espera}},
                 "fin_turno": {"ts": now + fts_delta, "marca": "sigo"}})


def ventana(ag):
    subprocess.run([os.environ["REAL_TMUX"], "new-window", "-d", "-t", os.environ["DIXI_TOWER_SESSION"] + ":", "-n", ag,
                    "bash " + os.path.join(T, "aux", "motor.sh") + " " + ag], check=True)
    time.sleep(0.8)


def rec(ag):
    try:
        return open(os.path.join(T, "recibido-" + ag + ".bin"), "rb").read().decode("utf-8", "replace")
    except OSError:
        return ""


def hook(ag, evento, **extra):
    ev = dict({"hook_event_name": evento, "cwd": os.path.join(T, "wt", ag), "session_id": "s"}, **extra)
    env = dict(os.environ, DIXI_AGENTE_PROYECTO=ag, DIXI_AGENTE_ID=ag, DIXI_AGENTES_HOME=H)
    subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "estado-hook.py")], input=json.dumps(ev), text=True,
                   env=env, check=True, capture_output=True)


def c1_hook():
    estado("c1h")
    antes = open(ruta("c1h")).read()
    time.sleep(0.05)
    hook("c1h", "Notification", message="Claude is waiting for your input")
    assert open(ruta("c1h")).read() == antes, "«waiting for your input» reescribio el estado"
    hook("c1h", "Notification", message="Claude needs your permission to use Bash")
    assert leer("c1h")["estado"] == "te_necesita", "una notificacion real debe seguir marcando te_necesita"


def c1_decidir():
    now = time.time()
    est = {"estado": "en_pausa", "actualizado": now - 5, "config": {"motor": "claude"},
           "fin_turno": {"ts": now - 50, "marca": "sigo"}, "ultimo_humano": None}
    pant = "⏺ hecho\n\n──────────\n❯\xa0\n──────────\n  ? for shortcuts"
    conf = {"activo": True, "max": 3, "espera": 45}
    pend = {"turno_ts": now - 50, "enviar_en": now - 1, "actualizado": now - 5,
            "huella": None}
    r, _ = auto.decidir(estado=est, conf=conf, auto={"pendiente": dict(pend, huella=auto.huella(est))}, pantalla=pant,
                        ahora=now, bloqueo_ts=None, limite="")
    assert r == "enviar", "sin cambios debe enviar, dio " + r
    est2 = dict(est, actualizado=now)
    r, m = auto.decidir(estado=est2, conf=conf, auto={"pendiente": dict(pend, huella=auto.huella(est))}, pantalla=pant,
                        ahora=now, bloqueo_ts=None, limite="")
    assert r == "enviar", "un cambio solo de actualizado no debe cancelar la gracia: %s %s" % (r, m)
    est3 = dict(est, estado="trabajando")
    r, _ = auto.decidir(estado=est3, conf=conf, auto={"pendiente": dict(pend, huella=auto.huella(est))}, pantalla=pant,
                        ahora=now, bloqueo_ts=None, limite="")
    assert r == "nada"


def c1_extremo():
    estado("c1e", espera=45)
    ventana("c1e")
    os.environ["DIXI_TOWER_AUTO_ESPERA"] = "2"
    auto.paso()
    assert (json.load(open(os.path.join(H, "auto", "c1e.json"))).get("pendiente")), "no se programo"
    hook("c1e", "Notification", message="Claude is waiting for your input")
    time.sleep(2.3)
    auto.paso()
    assert "[Dixi Tower · auto 1/3]" in rec("c1e"), "la notificacion cancelo la gracia: [%r]" % rec("c1e")
    del os.environ["DIXI_TOWER_AUTO_ESPERA"]


def c2():
    open(os.path.join(T, "tmux.log"), "w").close()
    old = os.environ["PATH"]
    os.environ["PATH"] = os.path.join(T, "bin") + os.pathsep + old
    try:
        ok = auto.enviar_texto("=no-existe:99", "hola")
    finally:
        os.environ["PATH"] = old
    log = open(os.path.join(T, "tmux.log")).read()
    assert ok is False, "debia devolver False"
    assert "send-keys" not in log, "se pulso Enter tras un pegado fallido: " + log


def c3():
    estado("c3", fts_delta=0.0, espera=45)
    ventana("c3")
    fts = leer("c3")["fin_turno"]["ts"]
    auto.paso(ahora=fts - 30)
    p = json.load(open(os.path.join(H, "auto", "c3.json"))).get("pendiente")
    assert p, "no se programo"
    assert p["enviar_en"] >= fts + 45 - 0.01, "enviar_en %.1f no respeta la espera desde fin_turno.ts (%.1f)" % (p["enviar_en"], fts + 45)
    # Sin ahora, la hora se toma por agente al procesarlo.
    estado("c3b", espera=45)
    ventana("c3b")
    a = leer("c3b")["fin_turno"]["ts"]
    auto.paso()
    p = json.load(open(os.path.join(H, "auto", "c3b.json")))["pendiente"]
    assert a + 45 - 0.01 <= p["enviar_en"] <= time.time() + 45 + 0.01


def m1():
    d = os.path.join(H, "auto")
    log = os.path.join(d, "registro.log")
    open(log, "w").write("x" * (1024 * 1024 + 10))
    auto._registrar("m1", "claude", 1, 3, "sigo", "enviado")
    assert os.path.exists(log + ".1"), "no roto a registro.log.1"
    assert os.path.getsize(log) < 1000 and os.path.getsize(log + ".1") > 1024 * 1024


def m2():
    open(os.path.join(T, "tmux.log"), "w").close()
    estado("m2")
    ventana("m2")
    old = os.environ["PATH"]
    os.environ["PATH"] = os.path.join(T, "bin") + os.pathsep + old
    try:
        auto.enviar_texto("=%s:m2" % os.environ["DIXI_TOWER_SESSION"], "a\x7fb\x80c\x9fd\x1be ñ")
    finally:
        os.environ["PATH"] = old
    c = open(os.path.join(T, "cargado.bin"), "rb").read().decode("utf-8")
    assert c == "abcd" + "e ñ", "quedaron controles: %r" % c


def m3():
    for i in ("es", "en"):
        cat = json.load(open(os.path.join(SRC, "locales", i + ".json"), encoding="utf-8"))
        assert "{s}" in cat.get("auto_insignia_en", ""), i + ": auto_insignia_en"
        v = cat.get("auto_insignia_usados", "")
        assert "{n}" in v and "{max}" in v, i + ": auto_insignia_usados"
    src = open(os.path.join(SRC, "panel.py"), encoding="utf-8").read()
    assert "'↻ {" not in src and 'f\'↻ ' not in src, "la insignia sigue hardcodeada en panel.py"


def m5():
    estado("m5")
    for contenido in ('{"usados": "abc"}', '{"usados": [1], "pendiente": {"enviar_en": "x", "turno_ts": 1}}', "no es json"):
        open(os.path.join(H, "auto", "m5.json"), "w").write(contenido)
        r = auto.resumen("m5")
        assert isinstance(r["usados"], int), "usados no es int: %r" % (r,)


def pantallas():
    base = "⏺ x\n\n──────────\n❯\xa0\n──────────\n"
    for extra in ("Would you like to proceed?\n", "  ❯ 2. Yes, and don't ask again\n", "  › 1. Allow\n"):
        assert auto._pantalla_libre(extra + base, "claude") == "pantalla", "no bloquea: " + repr(extra)
    assert auto._pantalla_libre(base, "claude") == ""


for nombre in sys.argv[1:]:
    globals()[nombre]()
PY

fallos=0 aciertos=0
caso() {
  local salida
  if salida="$(cd "$SRC" && python3 -B "$T/aux/py.py" "$2" 2>&1)"; then echo "  ok   $1"; aciertos=$((aciertos + 1))
  else echo "  FAIL $1"; printf '%s\n' "$salida" | tail -n 6 | cut -c1-240 | sed 's/^/         | /'; fallos=$((fallos + 1)); fi
}
echo "Robustez de auto-continuar"
caso "C1a. el hook ignora «waiting for your input» (no reescribe el estado) y sigue marcando las demas notificaciones" c1_hook
caso "C1b. decidir no cancela la gracia si solo cambia actualizado; si cambia el estado, si" c1_decidir
caso "C1c. gracia en curso + Notification «waiting for your input» -> envia igual" c1_extremo
caso "C2. si el pegado falla no se envia Enter" c2
caso "C3. enviar_en respeta la espera desde fin_turno.ts aunque ahora sea anterior; sin ahora se toma por agente" c3
caso "M1. registro.log rota a registro.log.1 pasado 1 MB" m1
caso "M2. enviar_texto quita DEL y los controles C1" m2
caso "M3. la insignia de la lista sale de los catalogos es/en" m3
caso "M5. resumen no falla con auto/<agente>.json corrupto" m5
caso "Pantallas: «Would you like to proceed» y menus con cursor numerado bloquean" pantallas
echo
if [ "$fallos" -eq 0 ]; then echo "Todo paso ($aciertos ok)."; else echo "$fallos prueba(s) fallaron, $aciertos ok."; fi
[ "$fallos" -eq 0 ]
