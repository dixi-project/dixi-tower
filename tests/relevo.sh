#!/usr/bin/env bash
# Pruebas del relevo al agente (src/dixi_tower/relevo.py): tras ejecutar comandos
# propuestos en la terminal del agente, el panel le cuenta qué se ejecutó y cómo salió.
#
# Usa una terminal bash real en un servidor de tmux propio (TMUX_TMPDIR): no toca
# ninguna ventana de agentes reales. Compatible con bash 3.2 (macOS) y con Ubuntu.
#
#   tests/relevo.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
TM_DIR="$(mktemp -d /tmp/dtr.XXXXXX)"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-relevo.XXXXXX")"
export TMUX_TMPDIR="$TM_DIR" SHELL=/bin/bash DIXI_TOWER_HOME="$T/datos" SRC
unset TMUX TMUX_PANE
SES="relevo-$$"
limpiar() { tmux kill-server 2>/dev/null; rm -rf "$TM_DIR" "$T"; }
trap limpiar EXIT

tmux new-session -d -s "$SES" -x 200 -y 50 -n term -- env PS1='$ ' bash --norc --noprofile
sleep 0.5

python3 -B - <<'PY'
import os, sys, time
sys.path.insert(0, os.environ["SRC"])
import relevo, shell

ses = f"relevo-{os.getpid()}"
wid = shell._salida("list-windows", "-a", "-F", "#{window_id}").split()[0]
fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

def esperar_libre():
    for _ in range(50):
        if shell.libre(wid):
            return True
        time.sleep(0.1)
    return False

def ejecutar(agente, cmd):
    assert esperar_libre()
    m = relevo.marca(wid)
    assert shell.enviar_texto(wid, cmd)
    relevo.registrar(agente, wid, cmd, m, "es")
    time.sleep(0.4)

reloj = [time.time() + 5]
def ya():
    reloj[0] += 3   # cada pasada, 3 s después: la terminal lleva libre más de QUIETA
    return reloj[0]

def pasada(est, esc, ahora=None):
    # Tres pasadas, como seis segundos del bucle real: cerrar la salida, ver la terminal
    # libre y comprobar que sigue libre más de QUIETA.
    for _ in range(3):
        relevo.tick(est, esc, ahora or ya())

entregas = []
def escribir(ag, texto):
    entregas.append((ag, texto)); return True
estado = {"v": (True, "trabajando")}
def estado_de(ag):
    return estado["v"]

ejecutar("ag", "echo primera-salida")
ejecutar("ag", "printf 'linea-a\\nlinea-b\\n'")
esperar_libre()
pasada(estado_de, escribir)
debe("con el agente trabajando no se entrega", entregas == [] and relevo.pendiente("ag"))
estado["v"] = (True, "te_necesita")
pasada(estado_de, escribir)
debe("con el agente esperando en un menú no se entrega", entregas == [])
estado["v"] = (False, "cerrado")
pasada(estado_de, escribir)
debe("con el agente apagado no se entrega y se conserva", entregas == [] and relevo.pendiente("ag"))

estado["v"] = (True, "en_pausa")
pasada(estado_de, escribir)
debe("en pausa se entrega una vez y se borra", len(entregas) == 1 and not relevo.pendiente("ag"))
texto = entregas[0][1] if entregas else ""
debe("el relevo nombra los dos comandos en orden",
     "1. `echo primera-salida`" in texto and "2. `printf 'linea-a\\nlinea-b\\n'`" in texto)
cuerpo1 = texto.split("2. `")[0]
debe("la salida de cada comando va con el suyo", "primera-salida" in cuerpo1.split("1. `")[1].split("\n", 1)[1]
     and "linea-a" in texto.split("2. `")[1] and "linea-b" in texto.split("2. `")[1] and "linea-a" not in cuerpo1)
debe("lleva cabecera e instrucción de limpiar", texto.startswith("[Dixi Tower]") and "limpia lo que ya quedó hecho" in texto)
pasada(estado_de, escribir)
debe("no se repite", len(entregas) == 1)

ejecutar("ag", "true")
esperar_libre()
pasada(estado_de, escribir)
debe("un comando sin salida lo dice", "(sin salida)" in entregas[-1][1] if len(entregas) == 2 else False)

# Un comando que llega mientras se escribe el relevo queda para el siguiente.
ejecutar("ag", "echo uno")
esperar_libre()
def escribir_con_carrera(ag, texto):
    relevo.registrar("ag", wid, "echo tarde", relevo.marca(wid), "es")
    entregas.append((ag, texto)); return True
pasada(estado_de, escribir_con_carrera)
debe("un comando enviado durante la entrega no se pierde", relevo.pendiente("ag") and "echo tarde" not in entregas[-1][1])
relevo._pendientes.clear()

# Si escribir falla, se reintenta en la siguiente pasada.
ejecutar("ag", "echo reintento")
esperar_libre()
pasada(estado_de, lambda ag, tx: False)
debe("si no se pudo escribir, sigue pendiente", relevo.pendiente("ag"))
pasada(estado_de, escribir)
debe("y se entrega en la siguiente", "echo reintento" in entregas[-1][1] and not relevo.pendiente("ag"))

ejecutar("ag", "echo vieja")
pasada(estado_de, escribir, reloj[0] + relevo.CADUCA + 10)
debe("un relevo de hace más de un día se descarta", not relevo.pendiente("ag"))
relevo._pendientes.clear()

# Caso real (zsh): el comando largo ocupa dos líneas sin marca de continuación y
# la segunda se colaba como «salida». Solo debe quedar la salida de verdad.
zsh = ["libre-1 % aws --profile dixi logs filter-log-events --log-group-name /aws/lambda/x --start-time $(( ($(date",
       "+%s) - 600) * 1000 )) --output text | tail -10",
       "evento-uno"]
cmd = "aws --profile dixi logs filter-log-events --log-group-name /aws/lambda/x --start-time $(( ($(date +%s) - 600) * 1000 )) --output text | tail -10"
debe("un comando partido en varias líneas no se cuela como salida", relevo._sin_comando(zsh, cmd) == ["evento-uno"])
debe("sin salida real queda vacío", relevo._sin_comando(zsh[:2], cmd) == [])
debe("si el comando no aparece, se quita solo la primera línea", relevo._sin_comando(["x", "y"], "otro") == ["y"])

largo = "echo " + "x" * 260 + " && echo fin-largo"
ejecutar("ag", largo)
esperar_libre()
pasada(estado_de, escribir)
ultimo = entregas[-1][1]
debe("en la terminal, un comando más ancho que ella deja solo su salida",
     "fin-largo" in ultimo.split("Salida (últimas líneas):")[-1] and "&& echo" not in ultimo.split("Salida (últimas líneas):")[-1])

# Modo «solo avisar»: qué se ejecutó, sin salida.
m = relevo.marca(wid); shell.enviar_texto(wid, "echo secreto-de-salida"); relevo.registrar("ag", wid, "echo secreto-de-salida", m, "es", detalle=False)
time.sleep(0.4); esperar_libre()
pasada(estado_de, escribir)
ultimo = entregas[-1][1]
debe("en modo aviso nombra el comando pero no manda su salida",
     "1. `echo secreto-de-salida`" in ultimo and "Salida" not in ultimo and "No te paso su salida" in ultimo
     and ultimo.count("secreto-de-salida") == 1)

# El panel se reinicia con un relevo pendiente (p. ej. el comando ejecutado reinicia el
# propio panel): el relevo está en disco y el panel nuevo lo recupera y lo entrega.
ruta = os.path.join(os.environ["DIXI_TOWER_HOME"], "relevo.json")
relevo.persistir(ruta)
antes = len(entregas)
estado["v"] = (True, "trabajando")
ejecutar("ag", "echo sobrevive-al-reinicio")
debe("el relevo pendiente queda escrito en disco", "sobrevive-al-reinicio" in open(ruta, encoding="utf-8").read())
relevo._pendientes.clear()          # el proceso del panel muere: la memoria se pierde
debe("tras el reinicio no queda nada en memoria", not relevo.pendiente("ag"))
relevo.persistir(ruta)              # arranca el panel nuevo
debe("el panel nuevo recupera el relevo del disco", relevo.pendiente("ag"))
estado["v"] = (True, "en_pausa")
esperar_libre()
pasada(estado_de, escribir)
debe("el relevo recuperado se entrega con su salida",
     len(entregas) == antes + 1 and "1. `echo sobrevive-al-reinicio`" in entregas[-1][1]
     and "sobrevive-al-reinicio" in entregas[-1][1].split("Salida (últimas líneas):")[-1])
debe("una vez entregado se borra del disco", "sobrevive-al-reinicio" not in open(ruta, encoding="utf-8").read())

# Si el comando no llegó a enviarse, su registro se deshace y no queda relevo que entregar.
relevo.registrar("ag", wid, "echo no-enviado", relevo.marca(wid), "es")
relevo.retirar("ag", "echo no-enviado")
debe("retirar deshace el registro de un comando que no se envió",
     not relevo.pendiente("ag") and "no-enviado" not in open(ruta, encoding="utf-8").read())

with open(ruta, "w", encoding="utf-8") as fh:
    fh.write('{"ag": {"wid": 7, "items": "x"}, "otro": [1]')
relevo.persistir(ruta)
debe("un archivo dañado no rompe el arranque ni crea relevos", not relevo.pendiente("ag") and not relevo.pendiente("otro"))

import config
debe("el ajuste relevo vale detalle por defecto y rechaza valores raros",
     config.normalizar({})["relevo"] == "detalle" and config.normalizar({"relevo": "x"})["relevo"] == "detalle"
     and config.normalizar({"relevo": "aviso"})["relevo"] == "aviso"
     and config.normalizar({}, {**config.normalizar({}), "relevo": "nada"})["relevo"] == "nada")

print("\nTodo pasó." if not fallos else f"\n{fallos} fallos.")
sys.exit(1 if fallos else 0)
PY
