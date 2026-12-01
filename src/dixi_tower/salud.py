"""Autorrevisión del panel: ruta de salud, registro de arranques y vigilante.

El servicio (launchd en macOS, systemd en Linux) ya relanza el panel si el proceso
muere. Lo que no ve es un panel vivo que dejó de responder. El vigilante es un hilo
del propio panel que se consulta a sí mismo por HTTP; si no obtiene respuesta varias
veces seguidas y hay un servicio que lo relance, termina el proceso para que arranque
uno nuevo. Sin servicio (panel en una ventana de tmux) solo lo anota: salir lo
dejaría apagado.

Límite conocido: si el proceso entero se congela, el vigilante se congela con él.

Compatible con Python 3.9.
"""
import os
import re
import shutil
import sys
import time
import urllib.error
import urllib.request

DIR = os.path.dirname(os.path.abspath(__file__))
ARRANQUE = time.time()
CADA = 30.0                 # segundos entre consultas
ESPERA = 10.0               # segundos que se espera cada respuesta
TOPE = 3                    # consultas seguidas sin respuesta para darlo por colgado
GRACIA = 120.0              # tras arrancar no se reinicia antes de este tiempo: evita bucles
SALIDA_COLGADO = 70         # código de salida cuando el vigilante termina el proceso
ETIQUETA_LAUNCHD = "com.dixi-project.dixi-tower"
TOPE_LOG = 1024 * 1024      # bytes a partir de los que se rota panel.log
COPIAS_LOG = 3              # copias que se guardan: panel.log.1 (la más reciente) … panel.log.3
CADA_LOG = 3600.0           # segundos entre revisiones del tamaño


def version():
    try:
        with open(os.path.join(DIR, "__init__.py"), encoding="utf-8") as fh:
            m = re.search(r'__version__\s*=\s*"([^"]+)"', fh.read())
        return m.group(1) if m else ""
    except OSError:
        return ""


def supervisado(entorno=None, padre=None):
    """True si un servicio relanza el panel cuando termina.

    La definición del servicio lo declara con DIXI_TOWER_SUPERVISED=1. Las instalaciones
    de macOS anteriores a esa variable se reconocen por launchd: es el proceso padre y
    pone su etiqueta en XPC_SERVICE_NAME.
    """
    entorno = os.environ if entorno is None else entorno
    if entorno.get("DIXI_TOWER_SUPERVISED") == "1":
        return True
    padre = os.getppid() if padre is None else padre
    return padre == 1 and entorno.get("XPC_SERVICE_NAME") == ETIQUETA_LAUNCHD


def vigilante_activo(entorno=None):
    entorno = os.environ if entorno is None else entorno
    return entorno.get("DIXI_TOWER_WATCHDOG") != "0"


def registrar(texto, salida=None):
    """Una línea con fecha en el log del panel. Con flush: el servicio redirige la salida a un
    archivo, Python la retiene en memoria y un SIGTERM se la lleva sin escribirla."""
    salida = sys.stdout if salida is None else salida
    try:
        print(f"{time.strftime('%Y-%m-%d %H:%M:%S')} [panel] {texto}", file=salida, flush=True)
    except (OSError, ValueError):
        pass


def rotar(ruta, tope=TOPE_LOG, copias=COPIAS_LOG):
    """Si el log pasa del tope, lo copia a ruta.1 (corriendo las copias anteriores) y lo vacía.

    Se vacía en vez de renombrarlo porque launchd y systemd lo tienen abierto en modo añadir:
    un archivo renombrado seguiría recibiendo sus líneas. Lo que se escriba entre la copia y
    el vaciado se pierde; es un instante y pasa como mucho una vez por hora.
    Devuelve True si rotó. Un error de disco no se propaga: el log no debe tumbar el panel.
    """
    try:
        if os.path.getsize(ruta) < tope:
            return False
        for n in range(copias - 1, 0, -1):
            if os.path.exists(f"{ruta}.{n}"):
                os.replace(f"{ruta}.{n}", f"{ruta}.{n + 1}")
        shutil.copyfile(ruta, f"{ruta}.1")
        with open(ruta, "r+b") as fh:
            fh.truncate(0)
        return True
    except OSError:
        return False


def mantener_log(ruta, cada=CADA_LOG, dormir=time.sleep, rotar=rotar, vueltas=None):
    """Bucle que revisa el tamaño del log cada hora. Los parámetros permiten probarlo sin esperas."""
    n = 0
    while vueltas is None or n < vueltas:
        n += 1
        dormir(cada)
        try:
            rotar(ruta)
        except Exception:
            pass


def estado(carpeta_datos, ahora=None):
    """Lo que responde GET /api/salud. Barato a propósito: no lanza procesos."""
    ahora = time.time() if ahora is None else ahora
    tmux = bool(shutil.which("tmux"))
    datos = os.path.isdir(carpeta_datos) and os.access(carpeta_datos, os.W_OK)
    return {"ok": tmux and datos, "version": version(), "pid": os.getpid(),
            "arranque": int(ARRANQUE), "activo_s": max(0, int(ahora - ARRANQUE)),
            "tmux": tmux, "datos": datos, "supervisado": supervisado()}


def responde(puerto, espera=ESPERA):
    """True si el panel contesta algo, aunque sea un error: lo que se vigila es que no esté colgado."""
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{puerto}/api/salud", timeout=espera):
            return True
    except urllib.error.HTTPError:
        return True
    except Exception:
        return False


def vigilar(puerto, consultar=None, salir=None, dormir=time.sleep, reloj=time.time, puede_salir=None,
            anotar=registrar, cada=CADA, tope=TOPE, gracia=GRACIA, vueltas=None):
    """Bucle del vigilante. Los parámetros permiten probarlo sin red ni esperas."""
    consultar = consultar or (lambda: responde(puerto))
    salir = salir or os._exit
    puede_salir = supervisado() if puede_salir is None else puede_salir
    inicio, fallos, avisado, n = reloj(), 0, False, 0
    while vueltas is None or n < vueltas:
        n += 1
        dormir(cada)
        try:
            bien = bool(consultar())
        except Exception:
            bien = False
        if bien:
            if fallos:
                anotar(f"el panel volvió a responder tras {fallos} consulta(s) sin respuesta")
            fallos, avisado = 0, False
            continue
        fallos += 1
        if fallos < tope:
            continue
        if not puede_salir:
            if not avisado:
                anotar(f"el panel no responde ({fallos} consultas seguidas); no hay servicio que lo relance: "
                       "reinícialo con `dixi-tower panel`")
                avisado = True
            continue
        if reloj() - inicio < gracia:
            if not avisado:
                anotar(f"el panel no responde ({fallos} consultas seguidas); arrancó hace poco, aún no se reinicia")
                avisado = True
            continue
        anotar(f"el panel no responde ({fallos} consultas seguidas): el vigilante lo termina para que el servicio lo relance")
        salir(SALIDA_COLGADO)
        return
