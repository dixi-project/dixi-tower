"""Relevo al agente tras ejecutar sus comandos propuestos.

Cuando la persona ejecuta desde el panel comandos que el agente propuso, el agente
no se entera: sigue proponiéndolos o da por pendiente lo que ya se hizo. Este
módulo anota cada comando enviado a la terminal del agente, recoge su salida
cuando la terminal queda libre y, cuando el agente está en pausa (terminó su
turno), le escribe qué se ejecutó y cómo salió para que siga y limpie.

No se escribe con el agente trabajando (le interrumpiría) ni con él esperando una
respuesta en un menú (el texto elegiría una opción): solo en «en_pausa».
Los relevos viven en memoria: si el panel se reinicia antes de entregarlos, se pierden.
"""
import threading
import time

import shell
from mensajes import t

LINEAS_SALIDA = 12          # últimas líneas de salida por comando
ANCHO_LINEA = 300
MAX_MENSAJE = 7000          # el envío al agente admite 8000
QUIETA = 2.0                # segundos con la terminal libre para dar la cola por terminada
CADUCA = 24 * 3600          # un relevo que no se pudo entregar en un día se descarta

_lock = threading.Lock()
_pendientes = {}            # agente -> {"wid", "idioma", "items": [{"cmd", "marca", "salida"}], "ultimo", "libre_desde"}


def _linea_absoluta(wid):
    """Línea del cursor contando el historial: sirve de marca para recortar la salida después."""
    v = shell._salida("display-message", "-p", "-t", wid, "#{history_size} #{cursor_y}").split()
    try:
        return int(v[0]) + int(v[1])
    except (IndexError, ValueError):
        return None


def marca(wid):
    """Llamar justo antes de enviar el comando a la terminal."""
    return _linea_absoluta(wid)


def registrar(agente, wid, cmd, marca_inicio, idioma=None):
    """El comando `cmd` se envió a la terminal `wid` del agente."""
    with _lock:
        p = _pendientes.get(agente)
        if not p or p["wid"] != wid:
            p = _pendientes[agente] = {"wid": wid, "idioma": idioma, "items": [], "ultimo": 0, "libre_desde": None}
        p["items"].append({"cmd": cmd, "marca": marca_inicio, "salida": None})
        p["ultimo"] = time.time()
        p["libre_desde"] = None


def _capturar(wid, desde, hasta):
    """Líneas absolutas [desde, hasta) del panel, sin la primera (el prompt con el comando)."""
    v = shell._salida("display-message", "-p", "-t", wid, "#{history_size}").strip()
    try:
        historia = int(v)
    except ValueError:
        return []
    inicio, fin = desde - historia, hasta - 1 - historia
    if fin < inicio:
        return []
    texto = shell._salida("capture-pane", "-p", "-J", "-t", wid, "-S", str(inicio), "-E", str(fin))
    lineas = texto.split("\n")[1:]
    while lineas and not lineas[-1].strip():
        lineas.pop()
    return [l[:ANCHO_LINEA] for l in lineas[-LINEAS_SALIDA:]]


def _cerrar_salidas(p):
    """Rellena la salida de los comandos ya terminados. El último, solo con la terminal libre."""
    items = p["items"]
    for n, it in enumerate(items):
        if it["salida"] is not None:
            continue
        if it["marca"] is None:      # no se pudo leer la posición al enviarlo: va sin salida
            it["salida"] = []
            continue
        siguiente = items[n + 1]["marca"] if n + 1 < len(items) else None
        if siguiente is None:
            if not shell.libre(p["wid"]):
                return
            ahora = _linea_absoluta(p["wid"])
            if ahora is None:
                it["salida"] = []
                continue
            siguiente = ahora      # la línea del cursor es el prompt nuevo: queda fuera
        it["salida"] = _capturar(p["wid"], it["marca"], siguiente)


def mensaje(p):
    """Texto del relevo para el agente."""
    i = p.get("idioma")
    partes = [t("relevo_cabecera", i)]
    for n, it in enumerate(p["items"], 1):
        partes.append(f"{n}. `{it['cmd']}`")
        if it["salida"]:
            partes.append(t("relevo_salida", i) + "\n" + "\n".join("   " + l for l in it["salida"]))
        else:
            partes.append(t("relevo_sin_salida", i))
    partes.append(t("relevo_cierre", i))
    texto = "\n".join(partes)
    return texto if len(texto) <= MAX_MENSAJE else texto[:MAX_MENSAJE - 20] + "\n[…]\n" + t("relevo_cierre", i)


def pendiente(agente):
    with _lock:
        return agente in _pendientes


def tick(estado_de, escribir, ahora=None):
    """Una pasada: cierra salidas y entrega los relevos listos.

    estado_de(agente) -> (viva, estado) · escribir(agente, texto) -> bool.
    """
    ahora = ahora or time.time()
    with _lock:
        agentes = list(_pendientes)
    for ag in agentes:
        with _lock:
            p = _pendientes.get(ag)
            if not p:
                continue
            if ahora - p["ultimo"] > CADUCA:
                del _pendientes[ag]
                continue
            _cerrar_salidas(p)
            if any(it["salida"] is None for it in p["items"]):
                p["libre_desde"] = None
                continue
            if not shell.libre(p["wid"]):
                p["libre_desde"] = None
                continue
            p["libre_desde"] = p["libre_desde"] or ahora
            if ahora - p["libre_desde"] < QUIETA:
                continue
        viva, estado = estado_de(ag)
        if not viva or estado != "en_pausa":
            continue
        with _lock:
            p = _pendientes.get(ag)
            if not p or ahora - p["ultimo"] < QUIETA:
                continue
            texto, entregados = mensaje(p), len(p["items"])
        if escribir(ag, texto):
            with _lock:
                if _pendientes.get(ag) is p:
                    # Un comando enviado mientras se escribía queda para el siguiente relevo.
                    del p["items"][:entregados]
                    if not p["items"]:
                        del _pendientes[ag]


def bucle(estado_de, escribir, cada=2.0):
    while True:
        try:
            tick(estado_de, escribir)
        except Exception:
            pass
        time.sleep(cada)
