"""Cola de avisos para la app de escritorio.

Con la app de macOS abierta y con permiso de avisos, la torre le entrega a ella los
avisos de los agentes, en vez de mostrarlos con terminal-notifier u osascript: así
salen con el ícono de Dixi Tower, el clic abre el agente en la app y nunca hay dos.

- La app consulta `GET /api/avisos-app` cada pocos segundos; esa consulta renueva
  `<datos>/avisos-app/.vivo` (el latido) y recoge la cola.
- Los hooks, al avisar, encolan si el latido tiene menos de `VIGENCIA` segundos; si
  no, avisan como siempre. Si la app se cierra, en unos segundos vuelve lo de antes.
"""
import json
import os
import re
import tempfile
import time

VIGENCIA = 15        # segundos sin latido tras los que la app ya no atiende (consulta cada 5)
CADUCA = 600         # un aviso de más de 10 minutos ya no sirve
MAXIMO = 20          # avisos por consulta
AGENTE_OK = re.compile(r"^[\w.@-]+$")


def carpeta(home):
    return os.path.join(home, "avisos-app")


def latido(home, vivo=True):
    """La app atiende (renueva el latido) o se cierra (lo borra)."""
    ruta = os.path.join(carpeta(home), ".vivo")
    if not vivo:
        try:
            os.unlink(ruta)
        except OSError:
            pass
        return
    os.makedirs(carpeta(home), exist_ok=True)
    with open(ruta, "w", encoding="utf-8") as fh:
        fh.write(str(int(time.time())))


def atiende(home):
    try:
        return time.time() - os.path.getmtime(os.path.join(carpeta(home), ".vivo")) < VIGENCIA
    except OSError:
        return False


def encolar(home, titulo, texto, agente):
    """Deja un aviso para la app: `<ns>-<agente>.json`, escrito de forma atómica."""
    if not AGENTE_OK.match(agente or ""):
        return
    dirc = carpeta(home)
    os.makedirs(dirc, exist_ok=True)
    datos = {"agente": agente, "titulo": str(titulo)[:120], "texto": str(texto)[:300]}
    fd, tmp = tempfile.mkstemp(dir=dirc, prefix=".", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(datos, fh, ensure_ascii=False)
        os.replace(tmp, os.path.join(dirc, f"{time.time_ns()}-{agente}.json"))
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def recoger(home):
    """Avisos en cola, en orden, y los borra. Descarta los rotos, los de agente inválido y los caducados."""
    dirc = carpeta(home)
    try:
        nombres = sorted(n for n in os.listdir(dirc) if n.endswith(".json") and not n.startswith("."))
    except OSError:
        return []
    avisos = []
    for n in nombres:
        if len(avisos) >= MAXIMO:
            break
        ruta = os.path.join(dirc, n)
        try:
            vigente = time.time() - os.path.getmtime(ruta) < CADUCA
            with open(ruta, encoding="utf-8") as fh:
                d = json.load(fh)
        except (OSError, ValueError):
            d, vigente = None, False
        try:
            os.unlink(ruta)
        except OSError:
            continue        # otra consulta lo recogió a la vez
        if not vigente or not isinstance(d, dict) or not AGENTE_OK.match(str(d.get("agente", ""))):
            continue
        avisos.append({"agente": d["agente"], "titulo": str(d.get("titulo", ""))[:120],
                       "texto": str(d.get("texto", ""))[:300]})
    return avisos
