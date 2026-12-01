"""Cola de tareas por proyecto: cuando un agente entrega, la torre lanza la siguiente tarea.

En cada proyecto activado en Configuración › Tareas (clave `cola` de la configuración global),
si ningún agente ocupa su plaza, la torre lanza la siguiente tarea `[ ]` con id del tablero
(`tasks/TASKS.md` de la rama base), por prioridad y saltando las bloqueadas. Es código
determinista, sin IA: no contesta preguntas por nadie. Un agente que pregunta, pide permiso o
está bloqueado sigue ocupando su plaza hasta que la persona lo atiende.

Frenos: el tope de tareas en revisión de Configuración, los límites de uso de la cuenta, una
espera tras un lanzamiento fallido y como mucho MAX_DIA lanzamientos por proyecto en 24 h. Nunca
lanza dos veces la misma tarea ni una que ya tenga agente.

El hilo vive dentro del panel y escribe solo `<datos>/cola/<proyecto>.json` y
`<datos>/cola/registro.log`.

Compatible con Python 3.9.
"""
import glob
import json
import os
import re
import subprocess
import tempfile
import threading
import time

import config

DIR = os.path.dirname(os.path.abspath(__file__))
INTERVALO = 60.0            # segundos entre pasadas
CADA_TABLERO = 300.0        # un proyecto libre no vuelve a leer el tablero antes de esto
ESPERA_FALLO = 600.0        # tras un lanzamiento fallido, no se reintenta antes de esto
MAX_DIA = 20                # lanzamientos por proyecto en 24 h, pase lo que pase
MAX_REGISTRO = 1024 * 1024
ID = re.compile(r"\bst:([0-9a-f]+)\b")
_cerrojo = threading.Lock()
_leido = {}                 # proyecto → última lectura del tablero (en memoria: basta)


def ocupa(estado, viva):
    """True si el agente ocupa la plaza de su proyecto."""
    if not viva or estado.get("estado") == "cerrado":
        return False
    ft = estado.get("fin_turno") if isinstance(estado.get("fin_turno"), dict) else {}
    return not (ft.get("marca") == "terminado" and estado.get("estado") == "en_pausa")


def decidir(conf, agentes, candidatas, memoria, ahora, limite="", en_revision=0, tope=0, trabajadas=()):
    """("lanzar", id) o ("nada", motivo). Pura: no lee ni escribe nada."""
    if sum(1 for a in agentes if ocupa(a, a.get("viva"))) >= conf.get("max_agentes", 1):
        return "nada", "ocupado"
    if limite:
        return "nada", "limite"
    if tope and en_revision > tope:
        return "nada", "tope_revision"
    fallo = memoria.get("fallo") if isinstance(memoria.get("fallo"), dict) else {}
    if isinstance(fallo.get("ts"), (int, float)) and ahora - fallo["ts"] < ESPERA_FALLO:
        return "nada", "espera_fallo"
    if sum(1 for ts in memoria.get("historial") or [] if ahora - ts < 86400) >= MAX_DIA:
        return "nada", "tope_dia"
    vistas = set(memoria.get("lanzadas") or []) | set(trabajadas)
    for tarea in candidatas:
        if tarea not in vistas:
            return "lanzar", tarea
    return "nada", "sin_tareas"


def ids_de_lista(texto):
    """Ids de la salida de `tareas.py lista`, en el mismo orden."""
    return [m.group(1) for m in (ID.search(l) for l in texto.splitlines()) if m]


def _carpeta():
    return os.path.join(config.HOME_AG, "cola")


def _leer_json(ruta):
    try:
        with open(ruta, encoding="utf-8") as fh:
            d = json.load(fh)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def _guardar(proyecto, memoria):
    os.makedirs(_carpeta(), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=_carpeta(), prefix=".cola-")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(memoria, fh, ensure_ascii=False)
    os.replace(tmp, os.path.join(_carpeta(), proyecto + ".json"))


def _registrar(proyecto, texto):
    os.makedirs(_carpeta(), exist_ok=True)
    ruta = os.path.join(_carpeta(), "registro.log")
    try:
        if os.path.getsize(ruta) > MAX_REGISTRO:
            os.replace(ruta, ruta + ".1")
    except OSError:
        pass
    with open(ruta, "a", encoding="utf-8") as fh:
        fh.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {proyecto} {texto}\n")


def _git(repo, *args, entrada=None):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, timeout=60, input=entrada)
    return r.stdout if r.returncode == 0 else ""


def leer_tareas(proyecto, reg):
    """(candidatas, en_revisión) del tablero de la rama base, igual que `dixi-tower siguiente`."""
    repo, base = reg.get("repo") or "", reg.get("base") or "main"
    if _git(repo, "remote", "get-url", "origin").strip():
        _git(repo, "fetch", "--quiet", "origin", base)
    ref = f"origin/{base}" if _git(repo, "show-ref", "--verify", f"refs/remotes/origin/{base}") else base
    texto = _git(repo, "show", f"{ref}:tasks/TASKS.md")
    if not texto:
        return [], 0

    def tareas(modo):
        r = subprocess.run(["python3", os.path.join(DIR, "tareas.py"), modo], input=texto,
                           capture_output=True, text=True, timeout=30)
        return r.stdout

    try:
        en_rev = int(tareas("revision").strip() or 0)
    except ValueError:
        en_rev = 0
    return ids_de_lista(tareas("lista")), en_rev


def lanzar(proyecto, tarea):
    """(ok, texto) de `dixi-tower lanzar <proyecto> <tarea>`, con la configuración global."""
    try:
        r = subprocess.run(["bash", os.path.join(DIR, "agentes.sh"), "lanzar", proyecto, tarea],
                           capture_output=True, text=True, timeout=240)
    except subprocess.TimeoutExpired:
        return False, "lanzar tardó más de 240 s"
    if r.returncode == 0:
        return True, next((l for l in r.stdout.splitlines() if l.startswith("AGENTE=")), "")
    lineas = [l for l in r.stderr.splitlines() if l.strip()]
    return False, (lineas[-1] if lineas else f"lanzar salió con {r.returncode}")[:300]


def _vivas():
    import auto     # misma resolución del nombre de la sesión tmux que auto-continuar
    r = subprocess.run(["tmux", "list-windows", "-t", auto._sesion(), "-F", "#W"],
                       capture_output=True, text=True, timeout=10)
    return set(r.stdout.splitlines()) if r.returncode == 0 else set()


def _agentes_por_proyecto(vivas):
    por = {}
    for ruta in glob.glob(os.path.join(config.HOME_AG, "estado", "*.json")):
        d = _leer_json(ruta)
        nombre = os.path.basename(ruta)[:-5]
        if d.get("proyecto"):
            por.setdefault(d["proyecto"], []).append(dict(d, agente=nombre, viva=nombre in vivas))
    return por


def _limite(agentes):
    """El límite de uso que reportó el agente más reciente del proyecto, o ''."""
    reciente = max(agentes, key=lambda a: a.get("actualizado") or 0, default=None)
    if not reciente:
        return ""
    try:
        return config.limite_alcanzado(reciente["agente"])
    except Exception:
        return ""


def _procesar(proyecto, reg, agentes, conf, ahora, leer, lanzar_):
    memoria = _leer_json(os.path.join(_carpeta(), proyecto + ".json"))
    # Lo barato primero: con la plaza ocupada no se toca la red ni el tablero.
    if decidir(conf, agentes, ["?"], {}, ahora)[1] == "ocupado":
        return
    if ahora - _leido.get(proyecto, 0) < CADA_TABLERO and memoria.get("motivo") == "sin_tareas":
        return
    _leido[proyecto] = ahora
    candidatas, en_rev = leer(proyecto, reg)
    trabajadas = {a.get("tarea") for a in agentes if a.get("tarea")}
    accion, valor = decidir(conf, agentes, candidatas, memoria, ahora, _limite(agentes), en_rev,
                            config.global_()["tope_revision"], trabajadas)
    if accion == "lanzar":
        ok, texto = lanzar_(proyecto, valor)
        if ok:
            memoria["lanzadas"] = (memoria.get("lanzadas") or [])[-200:] + [valor]
            memoria["historial"] = [ts for ts in memoria.get("historial") or [] if ahora - ts < 86400] + [ahora]
            memoria.pop("fallo", None)
            memoria["motivo"] = "lanzada"
            _registrar(proyecto, f"lanza st:{valor} {texto}".rstrip())
        else:
            memoria["fallo"] = {"ts": ahora, "tarea": valor, "texto": texto}
            memoria["motivo"] = "fallo"
            _registrar(proyecto, f"no pudo lanzar st:{valor}: {texto}")
    elif memoria.get("motivo") != valor:
        memoria["motivo"] = valor
        _registrar(proyecto, f"en espera: {valor}")
    else:
        return
    _guardar(proyecto, memoria)


def paso(ahora=None, leer_tareas=leer_tareas, lanzar=lanzar, vivas=_vivas):
    """Una pasada sobre los proyectos activados. Un fallo en uno no detiene a los demás."""
    conf = config.cola()
    if not conf["proyectos"]:
        return
    ahora = time.time() if ahora is None else ahora
    registro = _leer_json(os.environ.get("DIXI_AGENTES_REGISTRO") or os.path.join(config.HOME_AG, "proyectos.json"))
    with _cerrojo:
        por = _agentes_por_proyecto(vivas())
        for proyecto in conf["proyectos"]:
            reg = registro.get(proyecto)
            if not isinstance(reg, dict):
                continue
            try:
                _procesar(proyecto, reg, por.get(proyecto, []), conf, ahora, leer_tareas, lanzar)
            except Exception as ex:
                try:
                    _registrar(proyecto, f"error: {type(ex).__name__}: {ex}"[:300])
                except OSError:
                    pass


def bucle():
    """Hilo del panel: `paso()` cada INTERVALO segundos. Nunca termina por un error."""
    while True:
        try:
            paso()
        except Exception:
            pass
        time.sleep(INTERVALO)
