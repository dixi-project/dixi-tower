#!/usr/bin/env bash
# Cola de tareas por proyecto (src/dixi_tower/cola.py): cuando un agente entrega, la torre
# lanza la siguiente tarea [ ] del tablero de ese proyecto. Código determinista, sin IA.
#
# Todo ocurre en una carpeta temporal (HOME y datos propios). No usa tmux ni lanza agentes:
# la lectura del tablero, las ventanas vivas y el lanzamiento se sustituyen por funciones
# simuladas que `cola.paso()` acepta como parámetros.
#
# Contrato que fijan estas pruebas:
#   cola.decidir(conf, agentes, candidatas, memoria, ahora, limite, en_revision, tope, trabajadas)
#                → ("lanzar", id) o ("nada", motivo); motivo en ocupado|limite|tope_revision|
#                  espera_fallo|tope_dia|sin_tareas. Salta las tareas ya lanzadas por la cola y
#                  las que ya tienen un agente (`trabajadas`). Pura: no lee ni escribe nada.
#   cola.ocupa(estado, viva)   un agente vivo ocupa su plaza salvo que haya cerrado con
#                [[dixi:terminado]] y esté en pausa, o esté cerrado
#   cola.ids_de_lista(texto)   ids de la salida de `tareas.py lista`, en orden
#   cola.paso(ahora, leer_tareas, lanzar, vivas)  una pasada sobre los proyectos activos;
#                guarda <datos>/cola/<proyecto>.json y anota en <datos>/cola/registro.log
#   config.cola() / guardar_global({"cola": …})   {"proyectos": [...], "max_agentes": 1..5},
#                solo global, saneada; apagada por defecto
#   panel        /api/config trae "cola" y "proyectos_cola"; la pestaña Tareas trae
#                #aj-cola-lista y #aj-cola-max; el JS rellena la lista y envía c.cola;
#                claves cola_titulo, cola_ayuda, cola_max, cola_sin_proyectos en los 5 idiomas
#
#   tests/cola.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-cola.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export T SRC PYTHONPATH="$SRC"
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-cola-inexistente-$$"
export DIXI_TOWER_NOTIFY=0 DIXI_TOWER_AUTO=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"

python3 -B - <<'PY'
import json, os, sys
sys.path.insert(0, os.environ["SRC"])
import config
import cola

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

AHORA = 1_000_000.0
def ag(estado="en_pausa", marca=None, viva=True):
    d = {"estado": estado}
    if marca:
        d["fin_turno"] = {"ts": AHORA - 10, "marca": marca}
    return dict(d, viva=viva)

def dec(agentes=(), candidatas=("a1", "b2"), memoria=None, limite="", en_revision=0, tope=0, maximo=1, trabajadas=()):
    return cola.decidir({"max_agentes": maximo}, list(agentes), list(candidatas), memoria or {},
                        AHORA, limite, en_revision, tope, set(trabajadas))

print("1. Quién ocupa plaza")
debe("un agente trabajando ocupa", cola.ocupa({"estado": "trabajando"}, True))
debe("uno que pregunta ocupa (el proyecto espera a la persona)", cola.ocupa({"estado": "en_pausa", "fin_turno": {"marca": "pregunta"}}, True))
debe("uno bloqueado ocupa", cola.ocupa({"estado": "en_pausa", "fin_turno": {"marca": "bloqueado"}}, True))
debe("uno que pide permiso ocupa", cola.ocupa({"estado": "te_necesita", "fin_turno": {"marca": "terminado"}}, True))
debe("uno recién lanzado, sin turno, ocupa", cola.ocupa({"estado": "lanzando"}, True))
debe("uno que entregó con [[dixi:terminado]] y está en pausa libera su plaza",
     not cola.ocupa({"estado": "en_pausa", "fin_turno": {"marca": "terminado"}}, True))
debe("si tras entregar vuelve a trabajar, ocupa de nuevo", cola.ocupa({"estado": "trabajando", "fin_turno": {"marca": "terminado"}}, True))
debe("uno sin ventana viva no ocupa", not cola.ocupa({"estado": "trabajando"}, False))
debe("uno cerrado no ocupa", not cola.ocupa({"estado": "cerrado"}, True))

print("2. Decisión")
debe("sin agentes lanza la primera candidata", dec() == ("lanzar", "a1"))
debe("con la plaza ocupada no lanza", dec([ag("trabajando")]) == ("nada", "ocupado"))
debe("tras entregar lanza la siguiente", dec([ag(marca="terminado")]) == ("lanzar", "a1"))
debe("con dos plazas y una ocupada, lanza", dec([ag("trabajando")], maximo=2) == ("lanzar", "a1"))
debe("salta las ya lanzadas por la cola", dec(memoria={"lanzadas": ["a1"]}) == ("lanzar", "b2"))
debe("salta las que ya tienen un agente, aunque se lanzaran a mano", dec(trabajadas={"a1"}) == ("lanzar", "b2"))
debe("sin candidatas nuevas no hace nada", dec(memoria={"lanzadas": ["a1", "b2"]}) == ("nada", "sin_tareas"))
debe("sin tablero no hace nada", dec(candidatas=()) == ("nada", "sin_tareas"))
debe("con un límite de uso no lanza", dec(limite="semana 85% ≥ 80%") == ("nada", "limite"))
debe("respeta el tope de tareas en revisión", dec(en_revision=4, tope=3) == ("nada", "tope_revision"))
debe("en el tope justo aún lanza (igual que `lanzar`)", dec(en_revision=3, tope=3) == ("lanzar", "a1"))
debe("tope 0 es sin tope", dec(en_revision=50, tope=0) == ("lanzar", "a1"))
debe("tras un fallo espera antes de reintentar",
     dec(memoria={"fallo": {"ts": AHORA - 60}}) == ("nada", "espera_fallo"))
debe("pasada la espera reintenta",
     dec(memoria={"fallo": {"ts": AHORA - cola.ESPERA_FALLO - 1}}) == ("lanzar", "a1"))
debe("no pasa de MAX_DIA lanzamientos en 24 h",
     dec(memoria={"historial": [AHORA - 60] * cola.MAX_DIA}) == ("nada", "tope_dia"))
debe("los de hace más de 24 h no cuentan",
     dec(memoria={"historial": [AHORA - 90000] * cola.MAX_DIA}) == ("lanzar", "a1"))
debe("MAX_DIA es un freno razonable (entre 5 y 50)", 5 <= cola.MAX_DIA <= 50)

print("3. Lista del tablero")
lista = "P1  st:aa11  Primera\n--  st:bb22  Segunda\nP2  st:cc33  Tercera\n3 candidatas\n"
debe("ids en el orden de `tareas.py lista`", cola.ids_de_lista(lista) == ["aa11", "bb22", "cc33"])
debe("una lista vacía da []", cola.ids_de_lista("0 candidatas\n") == [])

print("4. Configuración")
debe("apagada por defecto", config.cola() == {"proyectos": [], "max_agentes": 1})
config.guardar_global({"cola": {"proyectos": ["web", "api", "web", "../mal", 7], "max_agentes": 9}})
debe("se guarda saneada: sin repetidos ni nombres inválidos, máximo 5 agentes",
     config.cola() == {"proyectos": ["web", "api"], "max_agentes": 5})
debe("no se cuela en la configuración de cada agente", "cola" not in config.normalizar({}))
config.guardar_global({"motor": "claude"})
debe("guardar otros ajustes no la borra", config.cola()["proyectos"] == ["web", "api"])
try:
    config.guardar_global({"cola": "todo"}); malo = False
except ValueError:
    malo = True
debe("un valor que no es objeto se rechaza sin tocar el archivo", malo and config.cola()["proyectos"] == ["web", "api"])

print("5. Una pasada (simulada)")
datos = os.environ["DIXI_TOWER_HOME"]
json.dump({"web": {"repo": "/x/web", "base": "main"}, "api": {"repo": "/x/api", "base": "main"},
           "otro": {"repo": "/x/otro", "base": "main"}},
          open(os.path.join(datos, "proyectos.json"), "w"))
config.guardar_global({"cola": {"proyectos": ["web", "api"], "max_agentes": 1}})
def estado(nombre, proyecto, **d):
    json.dump(dict({"agente": nombre, "proyecto": proyecto}, **d), open(os.path.join(datos, "estado", nombre + ".json"), "w"))
estado("web", "web", estado="en_pausa", fin_turno={"ts": AHORA - 5, "marca": "terminado"}, tarea="w1")
estado("api", "api", estado="trabajando", tarea="a1")
estado("otro", "otro", estado="en_pausa", fin_turno={"ts": AHORA - 5, "marca": "terminado"})
lanzados, leidos = [], []
def leer_tareas(clave, reg):
    leidos.append(clave)
    return ["w1", "w2"], 0
def lanzar(clave, tarea):
    lanzados.append((clave, tarea))
    return True, "AGENTE=%s@2" % clave
cola.paso(AHORA, leer_tareas=leer_tareas, lanzar=lanzar, vivas=lambda: {"web", "api", "otro"})
debe("lanza la siguiente solo en el proyecto activo que quedó libre", lanzados == [("web", "w2")])
debe("no relanza la tarea del agente que acaba de entregar (w1)", ("web", "w1") not in lanzados)
debe("no lee el tablero de un proyecto ocupado ni de uno sin activar", leidos == ["web"])
mem = json.load(open(os.path.join(datos, "cola", "web.json")))
debe("recuerda lo lanzado y cuándo", "w2" in mem["lanzadas"] and mem["historial"] == [AHORA])
log = open(os.path.join(datos, "cola", "registro.log"), encoding="utf-8").read()
debe("lo anota en cola/registro.log", "web" in log and "w2" in log)

estado("web@2", "web", estado="trabajando", tarea="w2")
lanzados.clear()
cola.paso(AHORA + 60, leer_tareas=leer_tareas, lanzar=lanzar, vivas=lambda: {"web", "web@2", "api"})
debe("con el nuevo agente trabajando no lanza otro", lanzados == [])

estado("web@2", "web", estado="en_pausa", fin_turno={"ts": AHORA + 100, "marca": "terminado"}, tarea="w2")
cola.paso(AHORA + 120, leer_tareas=leer_tareas, lanzar=lanzar, vivas=lambda: {"web", "web@2", "api"})
debe("con todo el tablero ya lanzado, se queda quieto", lanzados == [])

def lanzar_mal(clave, tarea):
    return False, "web tiene 5 tareas en revisión"
json.dump({}, open(os.path.join(datos, "cola", "web.json"), "w"))
os.remove(os.path.join(datos, "estado", "web@2.json"))
cola.paso(AHORA + 200, leer_tareas=leer_tareas, lanzar=lanzar_mal, vivas=lambda: {"web", "api"})
mem = json.load(open(os.path.join(datos, "cola", "web.json")))
debe("un lanzamiento fallido queda anotado con su motivo", mem.get("fallo", {}).get("ts") == AHORA + 200
     and "revisión" in mem["fallo"].get("texto", ""))
debe("y no se da por lanzada", "w2" not in mem.get("lanzadas", []))
lanzados.clear()
cola.paso(AHORA + 260, leer_tareas=leer_tareas, lanzar=lanzar, vivas=lambda: {"web", "api"})
debe("durante la espera tras el fallo no reintenta", lanzados == [])

def leer_revienta(clave, reg):
    raise OSError("sin red")
cola.paso(AHORA + 9999, leer_tareas=leer_revienta, lanzar=lanzar, vivas=lambda: {"api"})
debe("un error en un proyecto no detiene la pasada", True)
config.guardar_global({"cola": {"proyectos": [], "max_agentes": 1}})
lanzados.clear()
cola.paso(AHORA + 99999, leer_tareas=leer_tareas, lanzar=lanzar, vivas=lambda: set())
debe("apagada, no hace nada", lanzados == [])
sys.exit(1 if fallos else 0)
PY
r1=$?

echo "6. Panel"
python3 -B - <<'PY'
import json, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

d = panel.datos_config()
debe("/api/config trae la cola y los proyectos registrados", "cola" in d and isinstance(d.get("proyectos_cola"), list))
debe("los proyectos salen del registro", d["proyectos_cola"] == ["api", "otro", "web"])
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    tareas = h[h.index('id="pan-tareas"'):h.index("</div>", h.index('id="pan-tareas"'))]
    if not ('id="aj-cola-lista"' in tareas and 'id="aj-cola-max"' in tareas):
        debe("/%s/ la pestaña Tareas trae la lista y el máximo" % i, False)
    for k in ("cola_titulo", "cola_ayuda", "cola_max", "cola_sin_proyectos"):
        if not panel.CAT[i].get(k):
            debe("/%s/ falta la clave %s" % (i, k), False)
debe("la pestaña Tareas trae la cola en los 5 idiomas", fallos == 0)
debe("el JS rellena la lista y envía la cola", "rellenarCola(" in panel.JS and "c.cola=" in panel.JS)
sys.exit(1 if fallos else 0)
PY
r2=$?

echo
if [ "$r1" = 0 ] && [ "$r2" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
