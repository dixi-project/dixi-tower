#!/usr/bin/env bash
# Pruebas de auto-continuar: la torre envia un «continua» a un agente que termino su turno
# declarando `[[dixi:sigo]]` (src/dixi_tower/auto.py).
#
# Como tests/terminal.sh: todo ocurre en una carpeta temporal, con un motor falso (no abre
# ninguna sesion de modelo), un servidor de tmux propio (TMUX_TMPDIR) y un panel propio en un
# puerto libre. Compatible con bash 3.2 (macOS) y con Ubuntu.
#
# Contrato que fijan estas pruebas (el codigo debe respetarlo):
#
#   Marcador      ultima linea no vacia del mensaje COMPLETO, con strip(), que cumpla
#                 [[dixi:(terminado|pregunta|bloqueado|sigo)]]; si no, None.
#   Hooks         estado-hook.py (Stop)            -> estado.fin_turno = {"ts": float, "marca": str|None}
#                 estado-hook.py (UserPromptSubmit)-> estado.ultimo_humano = ts, salvo que el prompt
#                                                     empiece por «[Dixi Tower · auto»
#                 codex-notify.py                  -> estado.fin_turno igual
#                 guardia.py bloquear()            -> toca <datos>/auto/<agente>.bloqueo
#                                                     (agente = DIXI_AGENTE_ID o DIXI_AGENTE_PROYECTO;
#                                                     datos = DIXI_AGENTES_HOME, o DIXI_TOWER_HOME)
#   config        auto_continuar = {"activo": bool, "max": 1..10, "espera": 10..600};
#                 predeterminada {"activo": False, "max": 3, "espera": 45}; global y por agente
#                 (/api/config, /api/config/<agente>, guardar_config)
#   auto.py       decidir(estado=, conf=, auto=, pantalla=, ahora=, bloqueo_ts=, limite=) -> (accion, motivo)
#                   accion en nada|programar|esperar|enviar; `conf` es el dict auto_continuar
#                 paso(ahora=None)            recorre estado/*.json (una pasada del bucle)
#                 bucle()                     hilo: paso() cada DIXI_TOWER_AUTO_INTERVALO s (defecto 5)
#                 enviar_texto(destino, texto) pegado entre corchetes + Enter (lo usa panel.accion)
#                 humano(agente)              reinicia el contador (auto/<agente>.json: reinicio_ts)
#                 cancelar(agente)            auto/<agente>.json: cancelado_turno = fin_turno.ts
#                 resumen(agente)             dict {"estado": off|activo|pendiente|tope|sin_marca|
#                                                   limite|bloqueo, "usados": int, "max": int,
#                                                   "segundos": int|None}
#   Entorno       DIXI_TOWER_AUTO=0           no arranca el hilo en el panel
#                 DIXI_TOWER_AUTO_ESPERA=S    gracia en segundos (admite decimales, sin el minimo de 10)
#                 DIXI_TOWER_AUTO_INTERVALO=S pausa del bucle en segundos
#   Persistencia  <datos>/auto/<agente>.json: usados, turno_visto, pendiente, cancelado_turno,
#                 reinicio_ts, head. Sin archivos .tmp tras escribir.
#                 <datos>/auto/registro.log, JSONL: {"ts", "agente", "motor", "n", "max", "marca",
#                 "resultado": "enviado"|"rechazado", "motivo"}; motivos: limite, bloqueo, tope.
#   Caja          ultima linea que empiece por ❯ o ›; vacia si no hay mas texto o solo una
#                 sugerencia atenuada (ESC[2m). Sin linea de caja: no se continua.
#   Bloqueo       la guardia bloqueo en el turno si mtime(.bloqueo) > turno_visto (el fin del turno
#                 anterior que el bucle ya vio); el bucle marca el turno visto tambien al rechazar.
#   Texto         mensajes.t("auto_texto", idioma, n=N, max=M), con el prefijo «[Dixi Tower · auto N/M]»
#                 en es y en; idioma = estado.idioma (si falta, el del sistema)
#   Panel         POST /api/accion {"auto_cancelar": agente} (token; 403/404 como el resto);
#                 ficha: fila con t("auto_titulo"), data-auto-cancelar="<agente>" en el boton
#                 mientras haya cuenta atras, t("auto_usados", n=, max=) cuando esta activo con
#                 envios; lista: «↻ 30 s» (pendiente) o «auto 2/3»
#   i18n          locales/{es,en}.json: auto_titulo auto_activar auto_max auto_espera auto_ayuda
#                 auto_en («{s}») auto_usados («{n}», «{max}») auto_cancelar auto_tope auto_off
#                 auto_sin_marca auto_no_limite auto_no_bloqueo; mensajes.CATALOGO: auto_texto
#
#   tests/auto-continuar.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-auto.XXXXXX")"
T="$(cd "$T" && pwd -P)"
TM_DIR="$(mktemp -d /tmp/dta.XXXXXX)"
export T SRC AQUI TM_DIR
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-auto-$$"
export CODEX_HOME="$T/codex" TMUX_TMPDIR="$TM_DIR" SHELL=/bin/bash DIXI_TOWER_NOTIFY=0
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset TMUX TMUX_PANE DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_TOWER_PROJECTS DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL \
      LC_MESSAGES DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO DIXI_AGENTES_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE \
      GIT_OBJECT_DIRECTORY GIT_COMMON_DIR EMAIL DIXI_TOWER_AUTO DIXI_TOWER_AUTO_ESPERA DIXI_TOWER_AUTO_INTERVALO
export LANG=en_US.UTF-8
S="$DIXI_TOWER_SESSION"; export S
H="$DIXI_TOWER_HOME"; E="$H/estado"; A="$H/auto"; export H E A
fallos=0 aciertos=0
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 8 | LC_ALL=C cut -c1-240 | sed 's/^/         | /'; fi
  return 0
}
limpiar() {
  [ -s "$T/panel.pid" ] && kill "$(cat "$T/panel.pid")" 2>/dev/null
  [ -n "${GUARDIA_PID:-}" ] && kill "$GUARDIA_PID" 2>/dev/null
  tmux kill-server 2>/dev/null
  chmod -R u+rwx "$T" 2>/dev/null
  rm -rf "$T" "$TM_DIR"
}
trap limpiar EXIT
trap 'echo "  (tiempo total agotado)"; exit 124' TERM
# Vigilante: ninguna ejecucion pasa de 10 minutos.
( sleep 600; kill -TERM $$ 2>/dev/null ) >/dev/null 2>&1 &
GUARDIA_PID=$!

mkdir -p "$T/casa" "$T/aux" "$T/wt" "$E" "$A" "$H/uso" "$CODEX_HOME"
printf '[user]\n\tname = Prueba\n\temail = prueba@example.com\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"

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
espera() {
  local n=$(( $1 * 4 )) i=0
  while [ "$i" -lt "$n" ]; do
    eval "$2" >/dev/null 2>&1 && return 0
    sleep 0.25; i=$((i + 1))
  done
  return 1
}

# ── Ayudante de Python: fixtures, llamadas al modulo auto y a los hooks ──────
cat > "$T/aux/fx.py" <<'PY'
import html, json, os, re, subprocess, sys, time
SRC, H, T = os.environ["SRC"], os.environ["DIXI_TOWER_HOME"], os.environ["T"]
sys.path.insert(0, SRC)
sys.path.insert(1, os.path.join(SRC, "hooks"))


def opts(lst):
    return dict(a.split("=", 1) for a in lst if "=" in a)


def git(wt, *a):
    subprocess.run(["git", "-C", wt, *a], check=True, capture_output=True, timeout=30)


def worktree(ag):
    wt = os.path.join(T, "wt", ag)
    if not os.path.isdir(wt):
        os.makedirs(wt)
        git(wt, "init", "-q", "-b", "main", ".")
        open(os.path.join(wt, "README.md"), "w").write("hola\n")
        git(wt, "add", "-A")
        git(wt, "commit", "-q", "-m", "init")
    return wt


def ruta(ag):
    return os.path.join(H, "estado", ag + ".json")


def leer(ag):
    return json.load(open(ruta(ag)))


def guardar(ag, d):
    os.makedirs(os.path.dirname(ruta(ag)), exist_ok=True)
    with open(ruta(ag) + ".tmp", "w") as fh:
        json.dump(d, fh, ensure_ascii=False, indent=1)
    os.replace(ruta(ag) + ".tmp", ruta(ag))


def marca_de(o):
    m = o.get("marca", "sigo")
    return None if m == "none" else m


def estado(ag, o):
    now = time.time()
    motor = o.get("motor", "claude")
    cfg = {"motor": motor, "autonomia": "equilibrada", "subagentes": {"permitidos": True, "max": 3},
           "limites": {"semana": int(o.get("semana", 0)), "sesion": 0}, "tope_revision": 0}
    if o.get("activo", "1") != "omitir":
        cfg["auto_continuar"] = {"activo": o.get("activo", "1") == "1", "max": int(o.get("max", 3)),
                                 "espera": int(o.get("espera", 45))}
    d = {"agente": ag, "proyecto": ag, "estado": o.get("estado", "en_pausa"), "detalle": "", "tarea": "libre",
         "titulo": "prueba", "rama": "agente/" + ag, "worktree": worktree(ag), "session_id": None,
         "actualizado": now, "motor_sesion": motor, "config": cfg}
    if o.get("idioma", "es") != "ninguno":
        d["idioma"] = o.get("idioma", "es")
    if o.get("sin_fin") != "1":
        d["fin_turno"] = {"ts": now, "marca": marca_de(o)}
    guardar(ag, d)


def turno(ag, o):
    d = leer(ag)
    now = time.time()
    previo = (d.get("fin_turno") or {}).get("ts") or 0
    d["fin_turno"] = {"ts": max(previo + 0.01, now), "marca": marca_de(o)}
    d["estado"] = o.get("estado", "en_pausa")
    d["actualizado"] = now
    guardar(ag, d)


def bump(ag, o):
    d = leer(ag)
    d["actualizado"] = time.time()
    if o.get("estado"):
        d["estado"] = o["estado"]
    if o.get("humano") == "1":
        d["ultimo_humano"] = time.time()
    guardar(ag, d)


def autojson(ag, o):
    d = {"usados": int(o.get("usados", 0))}
    if "pendiente" in o:
        d["pendiente"] = {"turno_ts": leer(ag)["fin_turno"]["ts"], "enviar_en": time.time() + float(o["pendiente"])}
    os.makedirs(os.path.join(H, "auto"), exist_ok=True)
    json.dump(d, open(os.path.join(H, "auto", ag + ".json"), "w"))


def marcas_hook(ag, evento, texto, extra=None):
    ev = {"hook_event_name": evento, "cwd": worktree(ag), "session_id": "s"}
    if evento == "Stop":
        ev["last_assistant_message"] = texto
    if evento == "UserPromptSubmit":
        ev["prompt"] = texto
    env = dict(os.environ, DIXI_AGENTE_PROYECTO=ag, DIXI_AGENTE_ID=ag, DIXI_AGENTES_HOME=H, DIXI_TOWER_NOTIFY="0")
    r = subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "estado-hook.py")], input=json.dumps(ev),
                       text=True, env=env, capture_output=True, timeout=30)
    if r.returncode != 0:
        sys.exit("el hook salio con " + str(r.returncode) + " " + r.stderr[-200:])


def largo(token):
    relleno = "x" * 40 + "\n"
    if token == "@fin":
        return relleno * 50 + "[[dixi:sigo]]"
    if token == "@medio":
        return relleno * 25 + "[[dixi:sigo]]\n" + relleno * 25
    return token


cmd, a = sys.argv[1], sys.argv[2:]
if cmd == "estado":
    estado(a[0], opts(a[1:]))
elif cmd == "turno":
    turno(a[0], opts(a[1:]))
elif cmd == "bump":
    bump(a[0], opts(a[1:]))
elif cmd == "autojson":
    autojson(a[0], opts(a[1:]))
elif cmd == "commit":
    git(worktree(a[0]), "commit", "-q", "--allow-empty", "-m", "c" + str(time.time()))
elif cmd == "uso":
    datos = {k: float(v) for k, v in opts(a[1:]).items()}
    datos["motor"] = "claude"
    json.dump(datos, open(os.path.join(H, "uso", a[0] + ".json"), "w"))
elif cmd == "bloqueo":          # bloqueo AG DELTA: mtime = fin_turno.ts + DELTA
    p = os.path.join(H, "auto", a[0] + ".bloqueo")
    os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, "w").close()
    t = leer(a[0])["fin_turno"]["ts"] + float(a[1])
    os.utime(p, (t, t))
elif cmd == "paso":
    import auto
    auto.paso(ahora=time.time() + float(a[0]))
elif cmd == "humano":
    import auto
    auto.humano(a[0])
elif cmd == "cancelar":
    import auto
    auto.cancelar(a[0])
elif cmd == "resumen":
    import auto
    print(json.dumps(auto.resumen(a[0])))
elif cmd == "texto":
    import auto
    auto.enviar_texto(a[0], a[1])
elif cmd == "decidir":
    import auto
    o = opts(a)
    now = time.time()
    est = {"estado": "en_pausa", "actualizado": now - 5, "motor_sesion": "claude",
           "config": {"motor": "claude"}, "fin_turno": {"ts": now - 1, "marca": o.get("marca", "sigo") if o.get("marca") != "none" else None}}
    caja = "──────────\n❯\xa0\n──────────\n  ? for shortcuts"
    pant = {"limpia": "⏺ hecho\n\n" + caja,
            "permiso": "Do you want to proceed?\n ❯ 1. Yes\n   2. No\n Esc to cancel\n" + caja,
            "texto": "⏺ hecho\n\n──────────\n❯\xa0escribiendo\n──────────\n"}[o.get("pantalla", "limpia")]
    conf = {"activo": o.get("activo", "1") == "1", "max": 3, "espera": 45}
    bloq = now + 5 if o.get("bloqueo") == "1" else None
    r = auto.decidir(estado=est, conf=conf, auto={}, pantalla=pant, ahora=now, bloqueo_ts=bloq, limite=o.get("limite", ""))
    print(r[0])
elif cmd == "hook":              # hook AG Stop TEXTO
    marcas_hook(a[0], a[1], largo(a[2]))
elif cmd == "fin":               # imprime la marca guardada ("None" si es null, "SIN" si no hay fin_turno)
    ft = leer(a[0]).get("fin_turno")
    if ft is None:
        print("SIN")
    else:
        assert abs(ft["ts"] - time.time()) < 120, "fin_turno.ts no es de ahora: %r" % ft["ts"]
        print(ft["marca"])
elif cmd == "humanoestado":
    v = leer(a[0]).get("ultimo_humano")
    print("SIN" if v is None else repr(v))
elif cmd == "detalle":
    print(len(leer(a[0]).get("detalle", "")))
elif cmd == "codexhook":
    ev = {"type": "agent-turn-complete", "thread-id": "", "last-assistant-message": a[1]}
    env = dict(os.environ, DIXI_TOWER_NOTIFY="0")
    r = subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "codex-notify.py"), a[0], H, json.dumps(ev)],
                       env=env, capture_output=True, text=True, timeout=30)
    if r.returncode != 0:
        sys.exit("codex-notify salio con " + str(r.returncode))
elif cmd == "guardia":           # guardia AG COMANDO: imprime «codigo bloqueo(0|1)»
    env = dict(os.environ, DIXI_AGENTE="1", DIXI_AGENTE_ID=a[0], DIXI_AGENTE_PROYECTO=a[0],
               DIXI_AGENTES_HOME=H, DIXI_TOWER_HOME=H)
    r = subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "guardia.py")],
                       input=json.dumps({"tool_input": {"command": a[1]}}), text=True, env=env, capture_output=True, timeout=30)
    print(r.returncode, int(os.path.exists(os.path.join(H, "auto", a[0] + ".bloqueo"))))
elif cmd == "autoget":           # autoget AG CLAVE
    try:
        d = json.load(open(os.path.join(H, "auto", a[0] + ".json")))
        print(json.dumps(d.get(a[1])))
    except Exception:
        print("ERR")
elif cmd == "pendiente":
    try:
        d = json.load(open(os.path.join(H, "auto", a[0] + ".json")))
    except Exception:
        d = {}
    print(1 if d.get("pendiente") else 0)
elif cmd == "fts":
    print(repr(leer(a[0])["fin_turno"]["ts"]))
elif cmd == "rec":               # contenido recibido, sin marcas de pegado, CR visible
    try:
        b = open(os.path.join(T, "recibido-" + a[0] + ".bin"), "rb").read().decode("utf-8", "replace")
    except OSError:
        b = ""
    sys.stdout.write(b.replace("\x1b[200~", "").replace("\x1b[201~", "").replace("\r", "<CR>"))
elif cmd == "nrec":
    try:
        b = open(os.path.join(T, "recibido-" + a[0] + ".bin"), "rb").read().decode("utf-8", "replace")
    except OSError:
        b = ""
    print(b.count("[Dixi Tower · auto"))
elif cmd == "esperado":          # esperado IDIOMA N MAX
    from mensajes import t
    print(t("auto_texto", None if a[0] == "sistema" else a[0], n=int(a[1]), max=int(a[2])))
elif cmd == "reg":               # reg AG: «resultado:motivo» por linea
    try:
        lineas = open(os.path.join(H, "auto", "registro.log")).read().splitlines()
    except OSError:
        lineas = []
    for l in lineas:
        d = json.loads(l)           # cada linea debe ser JSON valido
        if d.get("agente") == a[0]:
            print("%s:%s" % (d.get("resultado"), d.get("motivo", "")))
elif cmd == "regjson":
    for l in open(os.path.join(H, "auto", "registro.log")).read().splitlines():
        d = json.loads(l)
        if d.get("agente") == a[0] and d.get("resultado") == "enviado":
            ok = all(k in d for k in ("ts", "agente", "motor", "n", "max", "marca", "resultado"))
            print(int(ok and d["n"] == int(a[1]) and d["max"] == int(a[2]) and d["marca"] == "sigo" and d["motor"] == "claude"))
            sys.exit(0)
    print(0)
elif cmd == "loc":               # loc IDIOMA CLAVE [k=v...]: texto del catalogo, escapado como HTML
    cat = json.load(open(os.path.join(SRC, "locales", a[0] + ".json"), encoding="utf-8"))
    print(html.escape(cat[a[1]].format(**{k: v for k, v in opts(a[2:]).items()})))
elif cmd == "locrx":             # locrx IDIOMA CLAVE: regex del texto con {s} = numero
    cat = json.load(open(os.path.join(SRC, "locales", a[0] + ".json"), encoding="utf-8"))
    print(re.escape(html.escape(cat[a[1]])).replace(r"\{s\}", "[0-9]+"))
elif cmd == "claves":
    claves = "auto_titulo auto_activar auto_max auto_espera auto_ayuda auto_en auto_usados auto_cancelar auto_tope auto_off auto_sin_marca auto_no_limite auto_no_bloqueo".split()
    cats = {i: json.load(open(os.path.join(SRC, "locales", i + ".json"), encoding="utf-8")) for i in ("es", "en")}
    for i, c in cats.items():
        faltan = [k for k in claves if not isinstance(c.get(k), str) or not c[k].strip()]
        assert not faltan, "faltan en %s.json: %s" % (i, faltan)
    assert cats["es"]["auto_titulo"] != cats["en"]["auto_titulo"], "auto_titulo igual en es y en"
    for i, c in cats.items():
        assert "{s}" in c["auto_en"], i + ": auto_en sin {s}"
        assert "{n}" in c["auto_usados"] and "{max}" in c["auto_usados"], i + ": auto_usados sin {n}/{max}"
    from mensajes import CATALOGO
    es, en = CATALOGO["auto_texto"]
    for tx in (es, en):
        assert tx.startswith("[Dixi Tower · auto {n}/{max}]"), "prefijo de auto_texto: " + tx[:40]
    assert es != en
elif cmd == "cfg":               # cfg AG|global JSON: guarda un config crudo (sin normalizar) en el estado
    d = leer(a[0])
    d["config"] = json.loads(a[1])
    guardar(a[0], d)
else:
    sys.exit("fx: orden desconocida " + cmd)
PY
fx() { (cd "$SRC" && tm 60 python3 -B "$T/aux/fx.py" "$@"); }

# ── Motor falso: pinta una consola y copia a recibido-<agente>.bin TODO byte que le llega ──
cat > "$T/aux/motor.sh" <<'EOF'
#!/usr/bin/env bash
AG="$1"
stty -echo -icanon -icrnl 2>/dev/null
: > "$T/recibido-$AG.bin"
cat <&0 >> "$T/recibido-$AG.bin" &
cat "$T/consola-$AG.txt"
while :; do
  if [ -s "$T/nueva-$AG.txt" ]; then printf '\033[2J\033[H'; cat "$T/nueva-$AG.txt"; rm -f "$T/nueva-$AG.txt"; fi
  sleep 0.2
done
EOF
CAJA='──────────────────────────────────────────────'
# consola TIPO ARCHIVO: limpia texto sugerida permiso arranque codex codex_espera codex_trabajando
consola() {
  local tipo="$1" f="$2"
  case "$tipo" in
    limpia)       printf '❯ prepara la entrega\n\n⏺ Listo el paso 1.\n\n%s\n❯\xc2\xa0\n%s\n  ? for shortcuts\n' "$CAJA" "$CAJA" > "$f" ;;
    texto)        printf '⏺ Listo el paso 1.\n\n%s\n❯\xc2\xa0escribiendo algo a medias\n%s\n  ? for shortcuts\n' "$CAJA" "$CAJA" > "$f" ;;
    sugerida)     printf '⏺ Listo el paso 1.\n\n%s\n❯\xc2\xa0\033[2mrun the tests\033[0m\n%s\n  ? for shortcuts\n' "$CAJA" "$CAJA" > "$f" ;;
    permiso)      printf '⏺ Bash(rm -rf x)\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n Esc to cancel\n%s\n❯\xc2\xa0\n%s\n  ? for shortcuts\n' "$CAJA" "$CAJA" > "$f" ;;
    arranque)     printf ' Do you trust the files in this folder?\n   Enter to confirm\n%s\n❯\xc2\xa0\n%s\n  ? for shortcuts\n' "$CAJA" "$CAJA" > "$f" ;;
    codex)        printf '› prepara la entrega\n\n• Hecho el paso 1.\n\n›\xc2\xa0\n  gpt-5 · Ready · ~/proyecto\n' > "$f" ;;
    codex_espera) printf '  Would you like to run the following command?\n  $ rm -rf x\n\n›\xc2\xa0\n  gpt-5 · Ready · ~/proyecto\n' > "$f" ;;
    codex_trabajando) printf '• Trabajando\n\n›\xc2\xa0\n  gpt-5 · Working · esc to interrupt\n' > "$f" ;;
  esac
}
tmux new-session -d -s "$S" -n base -x 200 -y 50 "sleep 3000" 2>/dev/null
# ventana AGENTE TIPO: ventana tmux con el motor falso y esa consola.
ventana() {
  consola "$2" "$T/consola-$1.txt"
  tmux new-window -d -t "$S:" -n "$1" "bash $T/aux/motor.sh $1" || return 1
  espera 10 "[ -n \"\$(tmux capture-pane -p -t '$S:$1' | tr -d ' \\n')\" ]"
}
# pantalla_nueva AGENTE TIPO: cambia lo que pinta el motor sin tocar su stdin.
pantalla_nueva() { consola "$2" "$T/nueva-$1.txt.tmp"; mv "$T/nueva-$1.txt.tmp" "$T/nueva-$1.txt"; espera 5 "[ ! -e '$T/nueva-$1.txt' ]"; sleep 0.4; }
# reinicio: deja el entorno como al principio (el registro de auditoria se conserva).
reinicio() {
  rm -f "$E"/*.json "$A"/*.json "$A"/*.bloqueo "$A"/*.tmp "$H"/uso/*.json "$T"/recibido-*.bin "$T"/consola-*.txt "$T"/nueva-*.txt 2>/dev/null
  tmux list-windows -t "$S" -F '#W' 2>/dev/null | grep -vx base | while read -r w; do tmux kill-window -t "$S:$w" 2>/dev/null; done
  return 0
}
caso() { debe "$1" "$2"; reinicio; }
# nada AGENTE: no llego ningun byte.
nada() { [ -z "$(fx rec "$1")" ] || { echo "$1 recibio: $(fx rec "$1")"; return 1; }; }
# cicla AGENTE: el turno (ya preparado) pasa por la programacion y por el envio tras la gracia.
cicla() { fx paso 0 && fx paso 46; }

echo "Auto-continuar de agentes con [[dixi:sigo]]"

# ═══ Hooks ═══════════════════════════════════════════════════════════════════
t_stop_marca() {
  local esperado texto
  # texto|marca esperada. El separador es «@@».
  while IFS= read -r par; do
    texto="${par%%@@*}"; esperado="${par##*@@}"
    texto="$(printf '%b' "$texto")"
    fx hook hk Stop "$texto" || return 1
    [ "$(fx fin hk)" = "$esperado" ] || { echo "«${texto}» dio marca '$(fx fin hk)', esperado '$esperado'"; return 1; }
  done <<'LISTA'
Hecho.\n[[dixi:sigo]]@@sigo
Hecho.\n[[dixi:sigo]]\n\n@@sigo
Hecho.\n   [[dixi:sigo]]   @@sigo
Dudas.\n[[dixi:pregunta]]@@pregunta
Listo.\n[[dixi:terminado]]@@terminado
Atascado.\n[[dixi:bloqueado]]@@bloqueado
[[dixi:sigo]]\nSigo luego@@None
Hola\n[[dixi:otro]]@@None
Hecho sin marcador@@None
Hecho [[dixi:sigo]] en la misma linea@@None
LISTA
  fx hook hk Stop @fin && [ "$(fx fin hk)" = sigo ] || { echo "mensaje largo con marcador al final: '$(fx fin hk)'"; return 1; }
  [ "$(fx detalle hk)" -le 300 ] || { echo "detalle de $(fx detalle hk) caracteres"; return 1; }
  fx hook hk Stop @medio && [ "$(fx fin hk)" = None ] || { echo "marcador en medio de un mensaje largo: '$(fx fin hk)'"; return 1; }
}
caso "H1. Stop guarda fin_turno.marca leyendo la ultima linea del mensaje COMPLETO (sigo/pregunta/terminado/bloqueado; intermedio, sin marcador o inexistente = None; detalle sigue en <=300)" t_stop_marca

t_humano() {
  local v1 v2 v3
  fx hook hk Stop "Hecho.
[[dixi:sigo]]" || return 1
  [ "$(fx humanoestado hk)" = SIN ] || { echo "Stop no debe fijar ultimo_humano"; return 1; }
  fx hook hk UserPromptSubmit "[Dixi Tower · auto 1/3] Continúa con el encargo." || return 1
  [ "$(fx humanoestado hk)" = SIN ] || { echo "un prompt de auto-continuar fijo ultimo_humano"; return 1; }
  fx hook hk UserPromptSubmit "haz otra cosa por favor" || return 1
  v1="$(fx humanoestado hk)"; [ "$v1" != SIN ] || { echo "un prompt humano no fijo ultimo_humano"; return 1; }
  sleep 0.1
  fx hook hk UserPromptSubmit "[Dixi Tower · auto 2/3] Continúa con el encargo." || return 1
  v2="$(fx humanoestado hk)"; [ "$v2" = "$v1" ] || { echo "el prompt automatico cambio ultimo_humano ($v1 -> $v2)"; return 1; }
  sleep 0.1
  fx hook hk UserPromptSubmit "otra instruccion" || return 1
  v3="$(fx humanoestado hk)"; [ "$v3" != "$v1" ] || { echo "un segundo prompt humano no actualizo ultimo_humano"; return 1; }
  fx hook hk Stop "ok
[[dixi:sigo]]" || return 1
  [ "$(fx humanoestado hk)" = "$v3" ] || { echo "Stop borro ultimo_humano"; return 1; }
}
caso "H2. UserPromptSubmit: el prefijo «[Dixi Tower · auto» no toca ultimo_humano; un prompt humano si, y Stop lo conserva" t_humano

t_codex_marca() {
  fx estado cx motor=codex marca=none || return 1
  fx codexhook cx "Listo el paso.
[[dixi:sigo]]" || return 1
  [ "$(fx fin cx)" = sigo ] || { echo "codex sigo: '$(fx fin cx)'"; return 1; }
  fx codexhook cx "Tengo una duda.
[[dixi:pregunta]]
" || return 1
  [ "$(fx fin cx)" = pregunta ] || { echo "codex pregunta: '$(fx fin cx)'"; return 1; }
  fx codexhook cx "[[dixi:sigo]]
pero sigo escribiendo" || return 1
  [ "$(fx fin cx)" = None ] || { echo "codex marcador fuera de la ultima linea: '$(fx fin cx)'"; return 1; }
  fx codexhook cx "sin marcador" || return 1
  [ "$(fx fin cx)" = None ]
}
caso "H3. codex-notify.py guarda el mismo fin_turno.marca desde last-assistant-message" t_codex_marca

t_guardia_bloqueo() {
  local r
  r="$(fx guardia gd 'ls -la')"
  [ "$r" = "0 0" ] || { echo "un comando permitido: '$r' (esperado «0 0»)"; return 1; }
  r="$(fx guardia gd 'gh pr merge 12')"
  [ "$r" = "2 1" ] || { echo "gh pr merge: '$r' (esperado «2 1»: exit 2 y .bloqueo creado)"; return 1; }
  [ -f "$A/gd.bloqueo" ]
}
caso "H4. la guardia al bloquear (exit 2) crea auto/<agente>.bloqueo; un comando permitido no lo crea" t_guardia_bloqueo

# ═══ Textos e i18n ═══════════════════════════════════════════════════════════
caso "I1. claves i18n del panel en es.json y en.json (13) y auto_texto en mensajes con el prefijo «[Dixi Tower · auto {n}/{max}]»" 'fx claves'

# ═══ decidir (puro) ══════════════════════════════════════════════════════════
t_decidir() {
  local r
  r="$(fx decidir)";                                [ "$r" = programar ] || { echo "caso base: '$r'"; return 1; }
  r="$(fx decidir activo=0)";                       [ "$r" = nada ] || { echo "desactivado: '$r'"; return 1; }
  r="$(fx decidir marca=pregunta)";                 [ "$r" = nada ] || { echo "pregunta: '$r'"; return 1; }
  r="$(fx decidir marca=none)";                     [ "$r" = nada ] || { echo "sin marcador: '$r'"; return 1; }
  r="$(fx decidir limite='Limite de uso')";         [ "$r" = nada ] || { echo "limite: '$r'"; return 1; }
  r="$(fx decidir bloqueo=1)";                      [ "$r" = nada ] || { echo "bloqueo: '$r'"; return 1; }
  r="$(fx decidir pantalla=permiso)";               [ "$r" = nada ] || { echo "permiso en pantalla: '$r'"; return 1; }
  r="$(fx decidir pantalla=texto)";                 [ "$r" = nada ] || { echo "caja con texto: '$r'"; return 1; }
}
caso "D1. auto.decidir (puro): programa solo en el caso limpio; nada si esta apagado, hay pregunta, falta el marcador, limite, bloqueo, permiso en pantalla o texto en la caja" t_decidir

# ═══ Bucle: CA1-CA8 con auto.paso(ahora=...) y tmux propio ═══════════════════
t_apagado() {
  fx estado of1 activo=omitir marca=sigo && ventana of1 limpia || return 1     # sin la clave: defecto
  fx estado of2 activo=0 marca=sigo && ventana of2 limpia || return 1
  cicla || return 1; fx paso 100; fx paso 1000
  sleep 0.6
  nada of1 && nada of2
}
caso "CA1. con auto_continuar apagado (por defecto o explicito) no se envia nada nunca, ni pasada la gracia" t_apagado

t_envio() {
  local esperado
  fx estado e1 marca=sigo && ventana e1 limpia || return 1
  esperado="$(fx esperado es 1 3)"
  fx paso 0 || return 1
  sleep 0.6; nada e1 || { echo "se envio al programar (antes de la gracia)"; return 1; }
  fx paso 40 || return 1
  sleep 0.6; nada e1 || { echo "se envio con 1 s de gracia pendiente"; return 1; }
  fx paso 46 || return 1
  espera 6 "[ -n \"\$(fx rec e1)\" ]" || { echo "no llego nada tras la gracia"; return 1; }
  sleep 0.6
  [ "$(fx rec e1)" = "${esperado}<CR>" ] || { echo "recibido: [$(fx rec e1)]"; echo "esperado: [${esperado}<CR>]"; return 1; }
  case "$esperado" in "[Dixi Tower · auto 1/3]"*) ;; *) echo "el texto no empieza por el prefijo"; return 1 ;; esac
  fx paso 47; fx paso 100; fx paso 1000
  sleep 0.6
  [ "$(fx nrec e1)" = 1 ] || { echo "envios: $(fx nrec e1), esperado exactamente 1"; return 1; }
  [ "$(fx autoget e1 usados)" = 1 ] || { echo "usados=$(fx autoget e1 usados)"; return 1; }
  [ "$(fx autoget e1 turno_visto)" = "$(fx fts e1)" ] || { echo "turno_visto=$(fx autoget e1 turno_visto) fin_turno=$(fx fts e1)"; return 1; }
  [ "$(fx pendiente e1)" = 0 ] || { echo "queda pendiente tras enviar"; return 1; }
  ls "$A" | grep -q '\.tmp$' && { echo "quedaron .tmp en auto/"; return 1; }
  [ "$(fx regjson e1 1 3)" = 1 ] || { echo "registro.log sin la linea JSON del envio 1/3"; return 1; }
  [ "$(fx reg e1 | grep -c '^enviado:')" = 1 ]
}
caso "CA2. sigo + caja vacia + sin permiso: nada durante la gracia; tras ella exactamente un texto «[Dixi Tower · auto 1/3] …» + Enter (ningun otro byte); usados=1, turno_visto, registro.log" t_envio

t_sugerida() {
  fx estado sg marca=sigo && ventana sg sugerida || return 1
  cicla || return 1
  espera 6 "[ -n \"\$(fx rec sg)\" ]" || { echo "una sugerencia atenuada cuenta como caja vacia: no se envio"; return 1; }
  sleep 0.5
  [ "$(fx rec sg)" = "$(fx esperado es 1 3)<CR>" ]
}
caso "CA2b. caja con solo una sugerencia atenuada (ESC[2m) cuenta como vacia y se envia" t_sugerida

t_codex_ok() {
  fx estado cxo motor=codex marca=sigo && ventana cxo codex || return 1
  cicla || return 1
  espera 6 "[ -n \"\$(fx rec cxo)\" ]" || { echo "Codex en «· Ready ·» con caja › vacia no recibio el continua"; return 1; }
  sleep 0.5
  [ "$(fx rec cxo)" = "$(fx esperado es 1 3)<CR>" ]
}
caso "CA2c. Codex (en_pausa por «· Ready ·», caja › vacia) tambien recibe el texto, solo pegado + Enter" t_codex_ok

t_marcas_no() {
  local m
  for m in terminado pregunta bloqueado none; do
    fx estado "m_$m" marca="$m" && ventana "m_$m" limpia || return 1
  done
  cicla || return 1; fx paso 100
  sleep 0.6
  for m in terminado pregunta bloqueado none; do nada "m_$m" || return 1; done
}
caso "CA3. terminado, pregunta, bloqueado o sin marcador (None, tambien marcador fuera de la ultima linea) no envian nada" t_marcas_no

t_estados_no() {
  fx estado n_ne estado=te_necesita marca=sigo && ventana n_ne limpia || return 1
  fx estado n_tr estado=trabajando marca=sigo && ventana n_tr limpia || return 1
  fx estado n_pe marca=sigo && ventana n_pe permiso || return 1
  fx estado n_ar marca=sigo && ventana n_ar arranque || return 1
  fx estado n_ce motor=codex marca=sigo && ventana n_ce codex_espera || return 1
  fx estado n_ct motor=codex marca=sigo && ventana n_ct codex_trabajando || return 1
  fx estado n_tx marca=sigo && ventana n_tx texto || return 1
  fx estado n_sv marca=sigo || return 1                       # sin ventana tmux
  cicla || return 1; fx paso 100
  sleep 0.6
  for a in n_ne n_tr n_pe n_ar n_ce n_ct n_tx; do nada "$a" || return 1; done
}
caso "CA4. te_necesita, trabajando, caja de permiso, aviso de arranque, CODEX_ESPERA, Codex trabajando, caja con texto humano y ventana inexistente: nada llega (ni una tecla)" t_estados_no

t_guardia_limite() {
  local r
  # Bloqueo de la guardia durante el turno 1 (despues del fin del turno anterior, que no hubo).
  fx estado bq marca=sigo && ventana bq limpia || return 1
  fx bloqueo bq -1 || return 1
  cicla || return 1
  sleep 0.6; nada bq || { echo "se envio pese al bloqueo de la guardia"; return 1; }
  fx reg bq | grep -qx 'rechazado:bloqueo' || { echo "registro: [$(fx reg bq | tr '\n' ' ')]"; return 1; }
  # El turno siguiente ya no esta bloqueado: se continua.
  fx turno bq marca=sigo || return 1
  cicla || return 1
  espera 6 "[ -n \"\$(fx rec bq)\" ]" || { echo "el turno siguiente (sin bloqueo nuevo) no continuo"; return 1; }
  # Limite de uso alcanzado: semana 80 y uso 95.
  fx estado lm marca=sigo semana=80 && ventana lm limpia || return 1
  fx uso lm semana=95 || return 1
  cicla || return 1
  sleep 0.6; nada lm || { echo "se envio con el limite de uso alcanzado"; return 1; }
  fx reg lm | grep -qx 'rechazado:limite' || { echo "registro limite: [$(fx reg lm | tr '\n' ' ')]"; return 1; }
}
caso "CA5. bloqueo de la guardia en el turno o limite de uso alcanzado: nada y motivo en registro.log (bloqueo / limite); el turno siguiente sin bloqueo si continua" t_guardia_limite

t_tope_y_reinicios() {
  local k n
  fx estado tp max=2 marca=sigo && ventana tp limpia || return 1
  cuenta() { fx nrec tp; }
  cicla || return 1; espera 5 "[ \"\$(cuenta)\" = 1 ]" || { echo "turno 1 no envio"; return 1; }
  fx turno tp marca=sigo; cicla || return 1; espera 5 "[ \"\$(cuenta)\" = 2 ]" || { echo "turno 2 no envio"; return 1; }
  fx turno tp marca=sigo; cicla || return 1; sleep 0.6
  [ "$(cuenta)" = 2 ] || { echo "envio mas alla del tope (max=2): $(cuenta)"; return 1; }
  fx reg tp | grep -qx 'rechazado:tope' || { echo "registro tope: [$(fx reg tp | tr '\n' ' ')]"; return 1; }
  [ "$(fx rec tp)" = "$(fx esperado es 1 2)<CR>$(fx esperado es 2 2)<CR>" ] || { echo "textos: [$(fx rec tp)]"; return 1; }
  # Un commit nuevo reinicia el contador.
  fx commit tp; fx turno tp marca=sigo; cicla || return 1
  espera 5 "[ \"\$(cuenta)\" = 3 ]" || { echo "un commit nuevo no reinicio el contador"; return 1; }
  fx turno tp marca=sigo; cicla || return 1; espera 5 "[ \"\$(cuenta)\" = 4 ]" || { echo "2/2 tras el commit no envio"; return 1; }
  fx turno tp marca=sigo; cicla || return 1; sleep 0.6
  [ "$(cuenta)" = 4 ] || { echo "no respeto el tope tras el reinicio por commit: $(cuenta)"; return 1; }
  # Un mensaje humano desde el panel (auto.humano) reinicia.
  fx humano tp; fx turno tp marca=sigo; cicla || return 1
  espera 5 "[ \"\$(cuenta)\" = 5 ]" || { echo "auto.humano no reinicio el contador"; return 1; }
  fx turno tp marca=sigo; cicla || return 1; espera 5 "[ \"\$(cuenta)\" = 6 ]" || return 1
  fx turno tp marca=sigo; cicla || return 1; sleep 0.6
  [ "$(cuenta)" = 6 ] || { echo "no respeto el tope tras auto.humano: $(cuenta)"; return 1; }
  # ultimo_humano (hook UserPromptSubmit) reinicia.
  fx bump tp humano=1; fx turno tp marca=sigo; cicla || return 1
  espera 5 "[ \"\$(cuenta)\" = 7 ]" || { echo "un cambio de ultimo_humano no reinicio el contador"; return 1; }
  # Los textos reinician la numeracion: 1/2 otra vez.
  [ "$(fx rec tp | sed 's/<CR>/\n/g' | grep -c 'auto 1/2')" = 4 ] || { echo "numeracion: [$(fx rec tp)]"; return 1; }
}
caso "CA6a. tras max envios no hay mas (registro «tope»); commit nuevo, auto.humano y ultimo_humano reinician el contador y la numeracion" t_tope_y_reinicios

t_tope_duro() {
  local i
  fx estado td max=3 marca=sigo && ventana td limpia || return 1
  i=1
  while [ "$i" -le 11 ]; do
    fx commit td; fx turno td marca=sigo; cicla || return 1
    sleep 0.35
    i=$((i + 1))
  done
  sleep 0.6
  [ "$(fx nrec td)" = 10 ] || { echo "envios seguidos sin humano: $(fx nrec td) (esperado 10: tope duro aunque haya commits)"; return 1; }
  [ "$(fx rec td | sed 's/<CR>/\n/g' | grep -c 'auto 1/3')" = 10 ] || { echo "numeracion: cada commit reinicia a 1/3"; return 1; }
  fx reg td | grep -qx 'rechazado:tope' || { echo "registro tope duro: [$(fx reg td | tr '\n' ' ')]"; return 1; }
  fx bump td humano=1; fx commit td; fx turno td marca=sigo; cicla || return 1
  espera 5 "[ \"\$(fx nrec td)\" = 11 ]" || { echo "tras intervencion humana debe volver a enviar"; return 1; }
}
caso "CA6b. tope duro: 10 envios seguidos sin intervencion humana aunque cada turno traiga un commit nuevo; un mensaje humano lo libera" t_tope_duro

t_gracia() {
  local fts
  # a) cambia el estado durante la gracia
  fx estado g1 marca=sigo && ventana g1 limpia || return 1
  fx paso 0 || return 1
  [ "$(fx pendiente g1)" = 1 ] || { echo "no quedo programado (auto/g1.json sin pendiente)"; return 1; }
  fx bump g1 || return 1
  fx paso 46; sleep 0.6; nada g1 || { echo "g1: se envio tras cambiar el estado"; return 1; }
  # b) la persona escribe: ultimo_humano y estado trabajando
  fx estado g2 marca=sigo && ventana g2 limpia || return 1
  fx paso 0
  fx bump g2 estado=trabajando humano=1
  fx paso 46; sleep 0.6; nada g2 || { echo "g2: se envio tras escribir la persona"; return 1; }
  # c) Cancelar
  fx estado g3 marca=sigo && ventana g3 limpia || return 1
  fx paso 0
  fx cancelar g3 || return 1
  fts="$(fx fts g3)"
  [ "$(fx autoget g3 cancelado_turno)" = "$fts" ] || { echo "cancelado_turno=$(fx autoget g3 cancelado_turno), fin_turno=$fts"; return 1; }
  fx paso 46; fx paso 100; fx paso 1000
  sleep 0.6; nada g3 || { echo "g3: se envio un turno cancelado"; return 1; }
  fx turno g3 marca=sigo; cicla || return 1
  espera 6 "[ -n \"\$(fx rec g3)\" ]" || { echo "g3: el turno siguiente (no cancelado) debe continuar"; return 1; }
  # d) aparece texto en la caja durante la gracia
  fx estado g4 marca=sigo && ventana g4 limpia || return 1
  fx paso 0
  pantalla_nueva g4 texto
  fx paso 46; sleep 0.6; nada g4 || { echo "g4: se envio sobre una caja con texto de la persona"; return 1; }
  # e) aparece una caja de permiso durante la gracia
  fx estado g5 marca=sigo && ventana g5 limpia || return 1
  fx paso 0
  pantalla_nueva g5 permiso
  fx paso 46; sleep 0.6; nada g5 || { echo "g5: se envio con una caja de permiso en pantalla"; return 1; }
}
caso "CA7. durante la gracia: cambio de estado, la persona escribe, Cancelar (solo ese turno), texto en la caja o caja de permiso: no se envia" t_gracia

t_idioma() {
  local en es sis
  fx estado i_es marca=sigo idioma=es && ventana i_es limpia || return 1
  fx estado i_en marca=sigo idioma=en && ventana i_en limpia || return 1
  fx estado i_no marca=sigo idioma=ninguno && ventana i_no limpia || return 1
  cicla || return 1
  espera 6 "[ -n \"\$(fx rec i_es)\" ] && [ -n \"\$(fx rec i_en)\" ] && [ -n \"\$(fx rec i_no)\" ]" || { echo "no llegaron los tres textos"; return 1; }
  sleep 0.5
  es="$(fx esperado es 1 3)"; en="$(fx esperado en 1 3)"; sis="$(fx esperado sistema 1 3)"
  [ "$es" != "$en" ] || { echo "los textos es y en son iguales"; return 1; }
  [ "$(fx rec i_es)" = "${es}<CR>" ] || { echo "es: [$(fx rec i_es)]"; return 1; }
  [ "$(fx rec i_en)" = "${en}<CR>" ] || { echo "en: [$(fx rec i_en)]"; return 1; }
  [ "$(fx rec i_no)" = "${sis}<CR>" ] || { echo "sin idioma en el estado debe usar el del sistema (LANG=en_US): [$(fx rec i_no)]"; return 1; }
  [ "$sis" = "$en" ] || { echo "el idioma del sistema de la prueba es en"; return 1; }
}
caso "CA8. el texto sale en el idioma del estado del agente (es/en) y, sin idioma, en el del sistema" t_idioma

t_enviar_texto() {
  ventana et limpia || return 1
  fx texto "$S:et" "hola mundo" || return 1
  espera 6 "[ -n \"\$(fx rec et)\" ]" || { echo "enviar_texto no llego"; return 1; }
  sleep 0.5
  [ "$(fx rec et)" = "hola mundo<CR>" ] || { echo "recibido: [$(fx rec et)]"; return 1; }
}
caso "ET. auto.enviar_texto(destino, texto) pega el texto y pulsa solo Enter" t_enviar_texto

# ═══ Panel con el hilo apagado: configuracion, ficha, lista, cancelar ════════
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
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
cat > "$T/aux/get.py" <<'PY'
import http.client, sys
puerto, ruta = int(sys.argv[1]), sys.argv[2]
c = http.client.HTTPConnection("127.0.0.1", puerto, timeout=30)
c.request("GET", ruta)
r = c.getresponse()
cuerpo = r.read().decode("utf-8", "replace")
print(r.status)
print(cuerpo)
PY
acc() { tm 60 python3 "$T/aux/acc.py" "$P" "$@"; }
get() { tm 60 python3 "$T/aux/get.py" "$P" "$@"; }
cod()    { printf '%s\n' "$1" | head -1; }
cuerpo() { printf '%s\n' "$1" | tail -n +2; }
cfg_get() { cuerpo "$(get "$1")" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['config'].get('auto_continuar'), sort_keys=True))"; }
arranca_panel() {   # arranca_panel [VAR=valor...]
  [ -s "$T/panel.pid" ] && { kill "$(cat "$T/panel.pid")" 2>/dev/null; sleep 0.4; }
  env "$@" python3 -B "$SRC/panel.py" "$P" >>"$T/panel.log" 2>&1 &
  echo $! > "$T/panel.pid"
  espera 15 "curl -s -m 1 http://127.0.0.1:$P/es/lista"
}
arranca_panel DIXI_TOWER_AUTO=0 || echo "  (el panel de prueba no arranco: $(tail -n 2 "$T/panel.log" | tr '\n' ' '))"

t_config_api() {
  local r
  [ "$(cfg_get /api/config)" = '{"activo": false, "espera": 45, "max": 3}' ] || { echo "global por defecto: $(cfg_get /api/config)"; return 1; }
  fx estado ca marca=sigo activo=omitir || return 1
  fx cfg ca '{"auto_continuar": {"activo": true, "max": 99, "espera": 1}}' || return 1
  [ "$(cfg_get /api/config/ca)" = '{"activo": true, "espera": 10, "max": 10}' ] || { echo "rangos altos/bajos: $(cfg_get /api/config/ca)"; return 1; }
  fx cfg ca '{"auto_continuar": {"activo": true, "max": 0, "espera": 99999}}' || return 1
  [ "$(cfg_get /api/config/ca)" = '{"activo": true, "espera": 600, "max": 1}' ] || { echo "rangos: $(cfg_get /api/config/ca)"; return 1; }
  fx cfg ca '{"auto_continuar": "basura"}' || return 1
  [ "$(cfg_get /api/config/ca)" = '{"activo": false, "espera": 45, "max": 3}' ] || { echo "basura: $(cfg_get /api/config/ca)"; return 1; }
  # Guardar global y por agente
  r="$(acc es --json '{"guardar_config": true, "config": {"auto_continuar": {"activo": true, "max": 0, "espera": 9999}}}')"
  [ "$(cod "$r")" = 200 ] || { echo "guardar global: $r"; return 1; }
  [ "$(cfg_get /api/config)" = '{"activo": true, "espera": 600, "max": 1}' ] || { echo "global guardada: $(cfg_get /api/config)"; return 1; }
  r="$(acc es --json '{"guardar_config": true, "agente": "ca", "config": {"auto_continuar": {"activo": false, "max": 5, "espera": 20}}}')"
  [ "$(cod "$r")" = 200 ] || { echo "guardar por agente: $r"; return 1; }
  [ "$(cfg_get /api/config/ca)" = '{"activo": false, "espera": 20, "max": 5}' ] || { echo "agente guardado: $(cfg_get /api/config/ca)"; return 1; }
  [ "$(cfg_get /api/config)" = '{"activo": true, "espera": 600, "max": 1}' ] || { echo "guardar al agente cambio la global"; return 1; }
  acc es --json '{"guardar_config": true, "config": {"auto_continuar": {"activo": false, "max": 3, "espera": 45}}}' >/dev/null
  [ "$(cfg_get /api/config)" = '{"activo": false, "espera": 45, "max": 3}' ]
}
caso "P1. /api/config y /api/config/<agente> devuelven auto_continuar normalizado (defecto, max 1..10, espera 10..600, basura) y guardar_config lo guarda global y por agente" t_config_api

t_ficha_lista() {
  local i p tit usados cancelar rx
  fx estado u1 marca=sigo || return 1; fx autojson u1 usados=0 pendiente=30 || return 1
  fx estado u2 marca=sigo || return 1; fx autojson u2 usados=2 || return 1
  fx estado u3 marca=sigo activo=0 || return 1
  for i in es en; do
    tit="$(fx loc "$i" auto_titulo)"; cancelar="$(fx loc "$i" auto_cancelar)"
    rx="$(fx locrx "$i" auto_en)"; usados="$(fx loc "$i" auto_usados n=2 max=3)"
    espera 10 "get /$i/agente/u1 | grep -qF 'data-auto-cancelar=\"u1\"'" || { echo "$i: ficha de u1 sin boton data-auto-cancelar=\"u1\""; return 1; }
    p="$(cuerpo "$(get "/$i/agente/u1")")"
    printf '%s' "$p" | grep -qF "$tit" || { echo "$i u1: falta la fila «${tit}»"; return 1; }
    printf '%s' "$p" | grep -qF "$cancelar" || { echo "$i u1: falta el texto «${cancelar}»"; return 1; }
    printf '%s' "$p" | grep -Eq "$rx" || { echo "$i u1: falta la cuenta atras ($rx)"; return 1; }
    p="$(cuerpo "$(get "/$i/agente/u2")")"
    printf '%s' "$p" | grep -qF "$usados" || { echo "$i u2: falta «${usados}»"; return 1; }
    printf '%s' "$p" | grep -qF 'data-auto-cancelar' && { echo "$i u2: boton Cancelar sin cuenta atras"; return 1; }
    p="$(cuerpo "$(get "/$i/agente/u3")")"
    printf '%s' "$p" | grep -qF "$(fx loc "$i" auto_off)" || { echo "$i u3: falta «$(fx loc "$i" auto_off)»"; return 1; }
    printf '%s' "$p" | grep -qF 'data-auto-cancelar' && { echo "$i u3: boton Cancelar con auto apagado"; return 1; }
  done
  p="$(cuerpo "$(get /es/lista)")"
  printf '%s' "$p" | grep -qF '↻' || { echo "lista sin la insignia ↻ del pendiente"; return 1; }
  printf '%s' "$p" | grep -qF 'auto 2/3' || { echo "lista sin la insignia «auto 2/3»"; return 1; }
  [ "$(printf '%s' "$p" | grep -oF 'auto 2/3' | wc -l | tr -d ' ')" = 1 ] || { echo "«auto 2/3» debe salir solo en u2"; return 1; }
}
caso "P2. ficha es/en: fila Auto-continuar, cuenta atras con boton Cancelar (u1), «n/max» (u2), apagado sin boton (u3); la lista muestra ↻ y «auto 2/3»" t_ficha_lista

t_resumen() {
  local r
  fx estado rs marca=sigo || return 1
  r="$(fx resumen rs)"; case "$r" in *'"estado": "activo"'*) ;; *) echo "activo sin envios: $r"; return 1 ;; esac
  fx autojson rs usados=1 pendiente=30 || return 1
  r="$(fx resumen rs)"; case "$r" in *'"estado": "pendiente"'*) ;; *) echo "pendiente: $r"; return 1 ;; esac
  case "$r" in *'"usados": 1'*'"max": 3'*|*'"max": 3'*'"usados": 1'*) ;; *) echo "usados/max: $r"; return 1 ;; esac
  fx cancelar rs || return 1
  r="$(fx resumen rs)"; case "$r" in *'"estado": "pendiente"'*) echo "tras cancelar sigue pendiente: $r"; return 1 ;; esac
  fx estado rs2 marca=sigo activo=0 || return 1
  r="$(fx resumen rs2)"; case "$r" in *'"estado": "off"'*) ;; *) echo "off: $r"; return 1 ;; esac
  fx estado rs3 marca=none || return 1
  r="$(fx resumen rs3)"; case "$r" in *'"estado": "sin_marca"'*) ;; *) echo "sin_marca: $r"; return 1 ;; esac
  fx estado rs4 marca=sigo max=2 || return 1; fx autojson rs4 usados=2 || return 1
  r="$(fx resumen rs4)"; case "$r" in *'"estado": "tope"'*) ;; *) echo "tope: $r"; return 1 ;; esac
}
caso "P3. auto.resumen(agente): activo, pendiente (con usados/max), cancelado deja de ser pendiente, off, sin_marca y tope" t_resumen

t_cancelar_api() {
  local r fts v
  ventana cn limpia && fx estado cn marca=sigo || return 1
  fts="$(fx fts cn)"
  for v in "--sin-token" "--token-malo" "--origin http://evil.example"; do
    r="$(acc es $v auto_cancelar=cn)"
    [ "$(cod "$r")" = 403 ] || { echo "$v: $(cod "$r"), esperado 403"; return 1; }
  done
  case "$(fx autoget cn cancelado_turno)" in ERR|null) ;; *) false ;; esac || { echo "una peticion rechazada cancelo"; return 1; }
  r="$(acc es auto_cancelar=noexiste)"; [ "$(cod "$r")" = 404 ] || { echo "agente desconocido: $r"; return 1; }
  r="$(acc es auto_cancelar=../x)";     [ "$(cod "$r")" = 404 ] || { echo "nombre invalido: $r"; return 1; }
  r="$(acc es auto_cancelar=cn)";       [ "$(cod "$r")" = 200 ] || { echo "cancelar: $r"; return 1; }
  [ "$(fx autoget cn cancelado_turno)" = "$fts" ] || { echo "cancelado_turno=$(fx autoget cn cancelado_turno), fin_turno=$fts"; return 1; }
}
caso "P4. POST auto_cancelar: 403 sin token, con token malo o con Origin ajeno; 404 agente desconocido o nombre invalido; con token guarda cancelado_turno = fin_turno.ts" t_cancelar_api

t_panel_texto_humano() {
  fx estado ph marca=sigo && ventana ph limpia || return 1
  r="$(acc es proyecto=ph texto="hola desde el panel")"
  [ "$(cod "$r")" = 200 ] || { echo "texto: $r"; return 1; }
  espera 6 "[ -n \"\$(fx rec ph)\" ]" || { echo "el texto no llego"; return 1; }
  sleep 0.5
  [ "$(fx rec ph)" = "hola desde el panel<CR>" ] || { echo "recibido: [$(fx rec ph)]"; return 1; }
  [ "$(fx autoget ph reinicio_ts)" != null ] && [ "$(fx autoget ph reinicio_ts)" != ERR ] || { echo "el texto humano del panel no dejo reinicio_ts en auto/ph.json"; return 1; }
}
caso "P5. accion texto del panel sigue pegando + Enter (via auto.enviar_texto) y cuenta como mensaje humano (reinicio_ts)" t_panel_texto_humano

# ═══ Panel con el hilo encendido, tiempos reales ═════════════════════════════
arranca_panel DIXI_TOWER_AUTO_ESPERA=3 DIXI_TOWER_AUTO_INTERVALO=0.3 || echo "  (el panel de prueba no arranco)"
t_hilo() {
  local t0 m
  ventana rt1 limpia && ventana rt2 limpia && ventana rt3 limpia && ventana rt4 limpia || return 1
  t0="$(python3 -c 'import time; print(time.time())')"
  fx estado rt1 marca=sigo && fx estado rt2 marca=sigo && fx estado rt3 marca=sigo activo=0 && fx estado rt4 marca=pregunta || return 1
  # rt2: se cancela durante la gracia
  espera 8 "[ \"\$(fx pendiente rt2)\" = 1 ]" || { echo "el hilo no programo rt2 (auto/rt2.json sin pendiente tras 8 s)"; return 1; }
  [ "$(cod "$(acc es auto_cancelar=rt2)")" = 200 ] || { echo "cancelar rt2"; return 1; }
  sleep 1
  nada rt1 || { echo "rt1 recibio antes de la gracia (3 s)"; return 1; }
  espera 10 "[ -n \"\$(fx rec rt1)\" ]" || { echo "el hilo no envio a rt1"; return 1; }
  m="$(python3 -c "import os,sys; print(os.stat(sys.argv[1]).st_mtime - float(sys.argv[2]))" "$T/recibido-rt1.bin" "$t0")"
  python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) >= 2.9 else 1)" "$m" || { echo "rt1 recibio a los $m s (gracia 3 s)"; return 1; }
  sleep 4
  [ "$(fx rec rt1)" = "$(fx esperado es 1 3)<CR>" ] || { echo "rt1: [$(fx rec rt1)]"; return 1; }
  nada rt2 || { echo "rt2 (cancelado) recibio"; return 1; }
  nada rt3 || { echo "rt3 (apagado) recibio"; return 1; }
  nada rt4 || { echo "rt4 (pregunta) recibio"; return 1; }
}
caso "B1. panel con el hilo encendido (gracia 3 s): rt1 recibe exactamente un texto y no antes; rt2 cancelado por la API, rt3 apagado y rt4 (pregunta) no reciben nada" t_hilo

echo
if [ "$fallos" -eq 0 ]; then echo "Todo paso ($aciertos ok)."; else echo "$fallos prueba(s) fallaron, $aciertos ok."; fi
[ "$fallos" -eq 0 ]
