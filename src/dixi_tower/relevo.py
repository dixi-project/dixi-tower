"""Relevo al agente tras ejecutar sus comandos propuestos.

Cuando la persona ejecuta desde el panel comandos que el agente propuso, el agente
no se entera: sigue proponiéndolos o da por pendiente lo que ya se hizo. Este
módulo anota cada comando enviado a la terminal del agente, recoge su salida
cuando la terminal queda libre y, cuando el agente está en pausa (terminó su
turno), le escribe qué se ejecutó y cómo salió para que siga y limpie.

No se escribe con el agente trabajando (le interrumpiría) ni con él esperando una
respuesta en un menú (el texto elegiría una opción): solo en «en_pausa».
Los relevos pendientes se guardan en disco (`persistir`): si el panel se reinicia antes de
entregarlos —por ejemplo, porque el comando ejecutado reinicia el propio panel—, los
recupera al arrancar y los entrega igual. Sin `persistir` viven solo en memoria.
"""
import json
import os
import re
import threading
import time

import shell
from mensajes import t

LINEAS_SALIDA = 12          # últimas líneas de salida por comando
ANCHO_LINEA = 300
MAX_ECO = 500               # el eco de cada comando se recorta a este largo
MAX_MENSAJE = 7000          # el envío al agente admite 8000
QUIETA = 2.0                # segundos con la terminal libre para dar la cola por terminada
CADUCA = 24 * 3600          # un relevo que no se pudo entregar en un día se descarta

_lock = threading.Lock()
_pendientes = {}            # agente -> {"wid", "idioma", "detalle", "items": [{"cmd", "marca", "salida"}], "ultimo", "libre_desde"}


_ruta = None                # archivo donde se guardan los pendientes; None = solo memoria
_guardado = None            # último texto escrito, para no reescribir en cada pasada


def _guardar():
    """Escribe los pendientes en disco si cambiaron. Llamar con `_lock` tomado."""
    global _guardado
    if not _ruta:
        return
    datos = {ag: {k: v for k, v in p.items() if k != "libre_desde"} for ag, p in _pendientes.items()}
    texto = json.dumps(datos, ensure_ascii=False)
    if texto == _guardado:
        return
    try:
        os.makedirs(os.path.dirname(_ruta), exist_ok=True)
        tmp = _ruta + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(texto)
        os.replace(tmp, _ruta)
        _guardado = texto
    except OSError:
        pass                # sin disco, el relevo sigue funcionando en memoria


def _valido(p):
    return (isinstance(p, dict) and isinstance(p.get("wid"), str) and isinstance(p.get("ultimo"), (int, float))
            and isinstance(p.get("items"), list) and p["items"]
            and all(isinstance(it, dict) and isinstance(it.get("cmd"), str)
                    and (it.get("marca") is None or isinstance(it["marca"], int))
                    and (it.get("salida") is None or isinstance(it["salida"], list)) for it in p["items"]))


def persistir(ruta):
    """Guarda los pendientes en `ruta` desde ahora y recupera los que dejó un panel anterior."""
    global _ruta, _guardado
    try:
        with open(ruta, encoding="utf-8") as fh:
            previos = json.load(fh)
    except (OSError, ValueError):
        previos = {}
    with _lock:
        _ruta, _guardado = ruta, None
        if isinstance(previos, dict):
            for ag, p in previos.items():
                if isinstance(ag, str) and ag not in _pendientes and _valido(p):
                    _pendientes[ag] = {"wid": p["wid"], "idioma": p.get("idioma"), "detalle": bool(p.get("detalle", True)),
                                       "items": [{"cmd": it["cmd"], "marca": it.get("marca"), "salida": it.get("salida")}
                                                 for it in p["items"]],
                                       "ultimo": p["ultimo"], "libre_desde": None}
        _guardar()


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


def registrar(agente, wid, cmd, marca_inicio, idioma=None, detalle=True):
    """El comando `cmd` se envió a la terminal `wid` del agente.

    detalle=False: el relevo solo dice qué se ejecutó, sin la salida (ajuste «relevo» = aviso).
    """
    with _lock:
        p = _pendientes.get(agente)
        if not p or p["wid"] != wid:
            p = _pendientes[agente] = {"wid": wid, "idioma": idioma, "detalle": detalle, "items": [], "ultimo": 0, "libre_desde": None}
        p["detalle"] = detalle
        p["items"].append({"cmd": cmd, "marca": marca_inicio, "salida": None})
        p["ultimo"] = time.time()
        p["libre_desde"] = None
        _guardar()


def retirar(agente, cmd):
    """Deshace el último `registrar` de `cmd`: el comando no llegó a enviarse a la terminal."""
    with _lock:
        p = _pendientes.get(agente)
        if p and p["items"] and p["items"][-1]["cmd"] == cmd and p["items"][-1]["salida"] is None:
            p["items"].pop()
            if not p["items"]:
                del _pendientes[agente]
            _guardar()


def _sin_comando(lineas, cmd):
    """Quita del principio las líneas que ocupa el prompt con el comando.

    Un comando largo ocupa varias líneas de la terminal y la shell (zsh) no siempre las
    marca como continuación, así que `capture-pane -J` no las une: se quitan líneas hasta
    que el texto acumulado contiene el comando entero (sin contar espacios). Si no se
    encuentra (la terminal lo redibujó), se quita solo la primera.
    """
    buscado = re.sub(r"\s", "", cmd)
    acumulado = ""
    for n, linea in enumerate(lineas):
        acumulado += re.sub(r"\s", "", linea)
        if buscado and buscado in acumulado:
            return lineas[n + 1:]
    return lineas[1:]


def _capturar(wid, desde, hasta, cmd=""):
    """Líneas absolutas [desde, hasta) del panel, sin el prompt con el comando."""
    v = shell._salida("display-message", "-p", "-t", wid, "#{history_size}").strip()
    try:
        historia = int(v)
    except ValueError:
        return []
    inicio, fin = desde - historia, hasta - 1 - historia
    if fin < inicio:
        return []
    texto = shell._salida("capture-pane", "-p", "-J", "-t", wid, "-S", str(inicio), "-E", str(fin))
    lineas = _sin_comando(texto.split("\n"), cmd)
    while lineas and not lineas[-1].strip():
        lineas.pop()
    return [l[:ANCHO_LINEA] for l in lineas[-LINEAS_SALIDA:]]


def _cerrar_salidas(p):
    """Rellena la salida de los comandos ya terminados. El último, solo con la terminal libre."""
    items = p["items"]
    if not shell.existe(p["wid"]):
        # La terminal se cerró: no habrá más salida. Se entrega lo que hay en vez de esperar 24 h.
        for it in items:
            if it["salida"] is None:
                it["salida"] = []
        return
    for n, it in enumerate(items):
        if it["salida"] is not None:
            continue
        if not p.get("detalle", True) and n + 1 < len(items):
            it["salida"] = []        # en modo aviso la salida no se manda: solo hay que saber que terminó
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
        it["salida"] = _capturar(p["wid"], it["marca"], siguiente, it["cmd"])


def mensaje(p):
    """Texto del relevo para el agente."""
    i = p.get("idioma")
    partes = [t("relevo_cabecera", i)]
    detalle = p.get("detalle", True)
    for n, it in enumerate(p["items"], 1):
        eco = it["cmd"] if len(it["cmd"]) <= MAX_ECO else it["cmd"][:MAX_ECO - 1] + "…"
        partes.append(f"{n}. `{eco}`")
        if not detalle:
            continue
        if it["salida"]:
            partes.append(t("relevo_salida", i) + "\n" + "\n".join("   " + l for l in it["salida"]))
        else:
            partes.append(t("relevo_sin_salida", i))
    cierre = t("relevo_cierre" if detalle else "relevo_cierre_aviso", i)
    texto = "\n".join(partes)
    # El cierre se reserva aparte: el recorte nunca se lo come.
    tope = MAX_MENSAJE - len(cierre) - 1
    if len(texto) > tope:
        texto = texto[:tope - 4] + "\n[…]"
    return texto + "\n" + cierre


def pendiente(agente):
    with _lock:
        return agente in _pendientes


def listo(agente):
    """True si el relevo del agente ya puede entregarse: salidas cerradas y terminal quieta.

    Con un comando que no termina (p. ej. `npm run dev`) es False, y no debe retener nada.
    """
    with _lock:
        p = _pendientes.get(agente)
        return bool(p) and p["libre_desde"] is not None and all(it["salida"] is not None for it in p["items"])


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
                _guardar()
                continue
            _cerrar_salidas(p)
            _guardar()
            if any(it["salida"] is None for it in p["items"]):
                p["libre_desde"] = None
                continue
            if shell.existe(p["wid"]) and not shell.libre(p["wid"]):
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
                    _guardar()


def bucle(estado_de, escribir, cada=2.0):
    while True:
        try:
            tick(estado_de, escribir)
        except Exception:
            pass
        time.sleep(cada)
