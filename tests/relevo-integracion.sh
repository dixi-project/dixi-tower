#!/usr/bin/env bash
# Integración del relevo al agente con auto-continuar y el panel:
#  1. escribir_relevo entrega por auto.enviar_texto a la ventana exacta del agente (texto filtrado).
#  2. Un relevo entregado cuenta como intervención humana (auto.humano); si falla, no.
#  3. El relevo tiene prioridad sobre auto-continuar (auto.retener).
#  4. Punta a punta: accion_shell «ejecutar» registra el relevo (y no con el modo «nada»).
#  5. Tamaño: el eco de cada comando se recorta a 500 caracteres y el mensaje cabe en 7000.
#
# Usa un servidor de tmux propio (TMUX_TMPDIR) y datos temporales: no toca ventanas de
# agentes reales. Compatible con bash 3.2 (macOS) y con Ubuntu.
#
#   tests/relevo-integracion.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
TM_DIR="$(mktemp -d /tmp/dtri.XXXXXX)"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-relevo-int.XXXXXX")"
SES="relint-$$"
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
signal.alarm(150)          # timeout global: una prueba colgada falla, no bloquea la CI
sys.path.insert(0, os.environ["SRC"])
import auto
POR_DEFECTO = getattr(auto, "retener", None)
import config, relevo, shell
import panel

SES = os.environ["SESSION"] if "SESSION" in os.environ else os.environ["DIXI_TOWER_SESSION"]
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

def esperar_libre(wid):
    for _ in range(60):
        if shell.libre(wid):
            return True
        time.sleep(0.1)
    return False

def estado_json(**extra):
    d = {"worktree": os.path.join(HOME, "worktrees", "ag"), "idioma": "es", "estado": "en_pausa", **extra}
    os.makedirs(os.path.join(HOME, "estado"), exist_ok=True)
    with open(config.ruta_estado("ag"), "w") as fh:
        json.dump(d, fh)
    return d

estado_json()
wid_ag = shell.ventana_agente(SES, "ag")
wid_otro = shell.ventana_agente(SES, "ag-otro")
envios = []
real_enviar = auto.enviar_texto
def captura(wid, texto, ok=True):
    envios.append((wid, texto)); return ok
auto.enviar_texto = lambda wid, texto: captura(wid, texto, True)

@caso("1. escribir_relevo entrega por auto.enviar_texto a la ventana exacta")
def _():
    debe("hay dos ventanas distintas (prefijo)", wid_ag and wid_otro and wid_ag != wid_otro)
    envios.clear()
    r = panel.escribir_relevo("ag", "hola \x1b[31mrojo\x1b mundo \x9b fin")
    debe("devuelve True y envía una vez", r is True and len(envios) == 1)
    debe("a la ventana del agente, no a la de prefijo", envios and envios[0][0] == wid_ag)

@caso("1b. enviar_texto real filtra \\x1b y \\x9b")
def _():
    auto.enviar_texto = real_enviar
    esperar_libre(wid_ag)
    import subprocess
    subprocess.run(["tmux", "send-keys", "-t", wid_ag, "cat > /dev/null", "Enter"])
    time.sleep(0.3)
    ok = auto.enviar_texto(wid_ag, "a\x1b[31mb\x9bc")
    time.sleep(0.4)
    pant = subprocess.run(["tmux", "capture-pane", "-p", "-t", wid_ag], capture_output=True, text=True).stdout
    subprocess.run(["tmux", "send-keys", "-t", wid_ag, "C-d"])
    debe("enviar_texto real aceptó y la pantalla no tiene ESC", ok and "a[31mbc" in pant.replace("^[", ""))
    auto.enviar_texto = lambda wid, texto: captura(wid, texto, True)

@caso("2. el relevo entregado cuenta como humano; si falla, no")
def _():
    base = {"usados": 2, "racha": 3, "pendiente": {"turno_ts": 1, "enviar_en": 9e9, "actualizado": 1}}
    auto._guardar_auto("ag", dict(base))
    relevo._pendientes.clear()
    relevo.registrar("ag", wid_ag, "echo x", None, "es")
    auto.enviar_texto = lambda wid, texto: captura(wid, texto, False)
    ok = panel.escribir_relevo("ag", "x")
    a = auto._leer_auto("ag")
    debe("si enviar_texto falla devuelve False", ok is False)
    debe("y no toca usados/racha/pendiente", a.get("usados") == 2 and a.get("racha") == 3 and "pendiente" in a)
    debe("y el relevo sigue pendiente", relevo.pendiente("ag"))
    auto.enviar_texto = lambda wid, texto: captura(wid, texto, True)
    ok = panel.escribir_relevo("ag", "x")
    a = auto._leer_auto("ag")
    debe("entregado: usados=0 y racha=0", ok is True and a.get("usados") == 0 and a.get("racha") == 0)
    debe("entregado: quita el pendiente de auto", "pendiente" not in a)
    relevo._pendientes.clear()

@caso("3. el relevo tiene prioridad sobre auto-continuar")
def _():
    debe("auto.retener existe y por defecto no retiene", callable(POR_DEFECTO) and POR_DEFECTO("ag") is False)
    debe("el panel enlaza auto.retener a relevo.listo", getattr(auto, "retener", None) is relevo.listo)
    auto.retener = relevo.listo        # el resto del caso no depende del enlace del panel
    fts = time.time() - 100
    est = estado_json(fin_turno={"ts": fts, "marca": "sigo"}, actualizado=5)
    conf = {"activo": True, "max": 3, "espera": 0}
    pend = {"turno_ts": fts, "enviar_en": fts + 1, "actualizado": 5}
    auto._ventana = lambda ag: wid_ag
    auto._capturar = lambda wid: "texto\n❯ \n"
    envios.clear()
    relevo._pendientes.clear()
    relevo.registrar("ag", wid_ag, "echo x", None, "es")
    relevo._pendientes["ag"]["libre_desde"] = fts
    for it in relevo._pendientes["ag"]["items"]:
        it["salida"] = []
    a = {"pendiente": dict(pend)}
    auto._avanzar("ag", est, conf, a, fts, time.time())
    debe("con relevo pendiente no se envía el «continúa»", envios == [])
    debe("y se conserva el pendiente de auto", a.get("pendiente") == pend and a.get("turno_visto") is None)
    relevo._pendientes.clear()
    auto._avanzar("ag", est, conf, a, fts, time.time())
    debe("vaciado el relevo, sí se envía", len(envios) == 1 and envios[0][0] == wid_ag)

@caso("4. punta a punta: accion_shell ejecutar registra el relevo")
def _():
    estado_json()
    relevo._pendientes.clear()
    panel.propuestos_de = lambda agente, fresco=False: {"comandos": [
        {"texto": c, "ejecutable": True} for c in ("echo uno-e2e", "echo dos-e2e")]}
    wid = shell.abrir(SES, "ag")
    debe("la terminal se abre y queda libre", bool(wid) and esperar_libre(wid))
    r = panel.accion_shell({"shell": "ag", "op": "ejecutar", "texto": "echo uno-e2e"})
    debe("ejecuta el comando propuesto", r == (200, "enviado"))
    debe("queda registrado en el relevo", relevo.pendiente("ag"))
    relevo._pendientes.clear()
    esperar_libre(wid)
    d = estado_json(config={"relevo": "nada"})
    r = panel.accion_shell({"shell": "ag", "op": "ejecutar", "texto": "echo dos-e2e"})
    debe("con modo nada se ejecuta", r == (200, "enviado"))
    debe("con modo nada no se registra", not relevo.pendiente("ag"))
    relevo._pendientes.clear()

@caso("5. tamaño del mensaje de relevo")
def _():
    salida = ["y" * 300] * 12
    p = {"wid": wid_ag, "idioma": "es", "detalle": True, "ultimo": 0, "libre_desde": None,
         "items": [{"cmd": "x" * 4000, "marca": None, "salida": salida}]}
    m = relevo.mensaje(p)
    linea = [l for l in m.split("\n") if l.startswith("1. `")]
    debe("el eco del comando se recorta a 500 con «…»",
         bool(linea) and len(linea[0]) <= 520 and "…" in linea[0] and "x" * 501 not in m)
    debe("el mensaje cabe en 7000", len(m) <= 7000)
    debe("termina en relevo_cierre y no es un mensaje de auto",
         m.endswith(panel.tr("relevo_cierre", "es")) and not m.startswith("[Dixi Tower · auto"))
    p["items"] = [{"cmd": "x" * 4000, "marca": None, "salida": salida} for _ in range(4)]
    m = relevo.mensaje(p)
    debe("con muchos comandos largos sigue ≤7000 y termina en el cierre",
         len(m) <= 7000 and m.endswith(panel.tr("relevo_cierre", "es")))
    debe("y cada eco sigue recortado", "x" * 501 not in m)

print("\nTodo pasó." if not fallos else f"\n{fallos} fallos.")
sys.exit(1 if fallos else 0)
PY
