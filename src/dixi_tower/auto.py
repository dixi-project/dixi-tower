"""Auto-continuar: la torre envía un «continúa» a un agente que terminó su turno con `[[dixi:sigo]]`.

Solo continúa si hay marcador, si la caja de entrada está vacía, si no hay ninguna caja de permiso
ni pregunta en pantalla y si no hubo bloqueo de la guardia ni límite de uso. Antes de enviar espera
un tiempo de gracia cancelable y vuelve a comprobarlo todo. Lo único que se escribe en la sesión del
agente es el texto (pegado) y `Enter`; nunca otra tecla.

El hilo vive dentro del panel y escribe solo `<datos>/auto/<agente>.json` y
`<datos>/auto/registro.log`; jamás toca el JSON de estado del agente.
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
from mensajes import t

MAX_RACHA = 10            # envíos seguidos sin intervención humana, pase lo que pase
MAX_RACHA_AUTONOMA = 30   # lo mismo en una sesión Autónoma, que trabaja hasta terminar
EDAD_MAX = 900            # un turno más viejo que esto (más la espera) ya no se continúa
AGENTE_VALIDO = re.compile(r"^[\w@-][\w.@-]*$")
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")
ATENUADO = re.compile(r"\x1b\[2m.*?(?:\x1b\[(?:0|22)m|$)")
INICIO_SGR = re.compile(r"^(?:\x1b\[[0-9;]*m)+")
# Motivos por los que un turno puede reconsiderarse en la pasada siguiente; el resto lo da por visto.
TRANSITORIOS = ("estado", "sin_ventana", "pantalla", "caja")
RECHAZOS = ("limite", "bloqueo", "tope")

# Textos de pantalla en los que una persona debe contestar (patrones centralizados, en minúsculas).
CLAUDE_ARRANQUE = ("Yes, I trust this folder", "Enter to confirm", "Do you trust the files in this folder?")
CLAUDE_ESPERA = ("Do you want to", "Would you like to proceed", "❯ 1. Yes", "Enter to select", "Esc to cancel")
MENU_NUMERADO = re.compile(r"^\s*[❯›]\s*\d+\.", re.M)
CODEX_ESPERA = ("Would you like to run the following command?", "Would you like to make the following edits?",
                "Press enter to confirm or esc to cancel", "Trust this folder?", "enter continue · esc")
OCUPADO = ("esc to interrupt", "· Working ·")

_cerrojo = threading.RLock()
_cerrojo_envio = threading.Lock()
_ultimo_error = {}

# El panel lo enlaza a relevo.listo: un relevo listo para entregarse tiene prioridad sobre auto-continuar.
retener = lambda agente: False
_retenido = {}


def _carpeta():
    return os.path.join(config.HOME_AG, "auto")


def _ruta(agente):
    return os.path.join(_carpeta(), agente + ".json")


def _leer_json(ruta):
    try:
        with open(ruta, encoding="utf-8") as fh:
            d = json.load(fh)
        return d if isinstance(d, dict) else {}
    except Exception:
        return {}


def _leer_auto(agente):
    return _leer_json(_ruta(agente))


def _guardar_auto(agente, d):
    os.makedirs(_carpeta(), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=_carpeta(), suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(d, fh, ensure_ascii=False)
        os.replace(tmp, _ruta(agente))
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


MAX_REGISTRO = 1024 * 1024


def _registrar(agente, motor, n, tope, marca, resultado, motivo=""):
    linea = {"ts": time.time(), "agente": agente, "motor": motor, "n": n, "max": tope, "marca": marca,
             "resultado": resultado, "motivo": motivo}
    try:
        os.makedirs(_carpeta(), exist_ok=True)
        ruta = os.path.join(_carpeta(), "registro.log")
        try:
            if os.path.getsize(ruta) > MAX_REGISTRO:
                os.replace(ruta, ruta + ".1")
        except OSError:
            pass
        with open(ruta, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(linea, ensure_ascii=False) + "\n")
    except OSError:
        pass


def _numero(nombre, respaldo):
    try:
        v = float(os.environ.get(nombre, ""))
        return v if v >= 0 else respaldo
    except ValueError:
        return respaldo


def _espera(conf):
    return _numero("DIXI_TOWER_AUTO_ESPERA", float(conf.get("espera", 45)))


def _tmux(*args):
    try:
        r = subprocess.run(("tmux",) + args, capture_output=True, text=True, timeout=5)
        return r.stdout if r.returncode == 0 else None
    except Exception:
        return None


def _sesion():
    fija = config.entorno("DIXI_TOWER_SESSION", "DIXI_AGENTES_SESION")
    if fija:
        return fija
    vivas = (_tmux("list-sessions", "-F", "#S") or "").splitlines()
    return "agentes" if "agentes" in vivas and "dixi-tower" not in vivas else "dixi-tower"


def _ventana(agente):
    """Id de la ventana del agente por nombre EXACTO (tmux resuelve `sesion:nombre` por prefijo), o None."""
    for linea in (_tmux("list-windows", "-t", "=" + _sesion(), "-F", "#{window_id}|#{window_name}") or "").splitlines():
        wid, _, nombre = linea.partition("|")
        if nombre == agente:
            return wid
    return None


def _capturar(wid):
    return _tmux("capture-pane", "-e", "-p", "-t", wid)


def _head(wt):
    if not isinstance(wt, str) or not os.path.isdir(wt):
        return None
    try:
        r = subprocess.run(["git", "-C", wt, "rev-parse", "HEAD"], capture_output=True, text=True, timeout=5)
        return r.stdout.strip() or None if r.returncode == 0 else None
    except Exception:
        return None


def enviar_texto(destino, texto):
    """Pega `texto` en la ventana `destino` (pegado entre corchetes) y pulsa solo Enter. True si tmux aceptó todo."""
    limpio = "".join(ch for ch in texto.strip() if ch in "\n\t" or (ord(ch) >= 32 and not 0x7f <= ord(ch) <= 0x9f))
    with _cerrojo_envio:
        try:
            ok = subprocess.run(["tmux", "load-buffer", "-b", "dixi-tower-envio", "-"], input=limpio, text=True,
                                capture_output=True, timeout=5).returncode == 0
            ok = ok and subprocess.run(["tmux", "paste-buffer", "-p", "-d", "-b", "dixi-tower-envio", "-t", destino],
                                       capture_output=True, timeout=5).returncode == 0
            if not ok:
                return False
            time.sleep(0.3)
            return subprocess.run(["tmux", "send-keys", "-t", destino, "Enter"], capture_output=True,
                                  timeout=5).returncode == 0
        except Exception:
            return False


def _cola(pantalla):
    lineas = pantalla.splitlines()
    while lineas and not ANSI.sub("", lineas[-1]).strip():
        lineas.pop()
    return lineas[-30:]


def _caja(lineas):
    """Texto de la última caja de entrada (línea que empieza por ❯ o ›), sin sugerencia atenuada; None si no hay caja."""
    for linea in reversed(lineas):
        sin = INICIO_SGR.sub("", linea)
        if sin[:1] in ("❯", "›"):
            return ANSI.sub("", ATENUADO.sub("", sin[1:])).strip(" \xa0")
    return None


def _pantalla_libre(pantalla, motor):
    """"" si la pantalla permite continuar; si no, el motivo."""
    motor = config.motor_base(motor) or motor
    lineas = _cola(pantalla)
    cola = ANSI.sub("", "\n".join(lineas)).lower()
    if MENU_NUMERADO.search(cola) or any(p.lower() in cola for p in CLAUDE_ARRANQUE + CLAUDE_ESPERA + CODEX_ESPERA + OCUPADO):
        return "pantalla"
    if motor == "codex" and "· ready ·" not in cola:
        return "pantalla"
    caja = _caja(lineas)
    return "" if caja == "" else "caja"


def efectiva(conf, estado):
    """La conf de auto_continuar con la que se decide. Una sesión Autónoma trabaja hasta terminar:
    Auto-continuar siempre activo y una racha mayor; `max` (seguidas sin un commit nuevo) y `espera`
    son los configurados. Pura: devuelve un dict nuevo y no toca `conf`."""
    estado = estado if isinstance(estado, dict) else {}
    autonomia = estado.get("autonomia_sesion") or (estado.get("config") or {}).get("autonomia")
    if autonomia != "autonoma":
        return conf
    return dict(conf, activo=True, racha_max=MAX_RACHA_AUTONOMA)


def decidir(estado, conf, auto, pantalla, ahora, bloqueo_ts, limite):
    """(accion, motivo) con accion en nada|programar|esperar|enviar. Pura: no lee ni escribe nada."""
    if not conf.get("activo"):
        return "nada", "off"
    motor = (estado.get("config") or {}).get("motor") or "claude"
    if config.motor_base(motor) is None:
        return "nada", "motor"
    ft = estado.get("fin_turno") if isinstance(estado.get("fin_turno"), dict) else {}
    fts = ft.get("ts")
    if not isinstance(fts, (int, float)):
        return "nada", "sin_turno"
    if fts <= (auto.get("turno_visto") or 0):
        return "nada", "visto"
    if auto.get("cancelado_turno") == fts:
        return "nada", "cancelado"
    if ft.get("marca") != "sigo":
        return "nada", "marca"
    if ahora - fts > EDAD_MAX + _espera(conf):
        return "nada", "viejo"
    if estado.get("estado") != "en_pausa":
        return "nada", "estado"
    if pantalla is None:
        return "nada", "sin_ventana"
    if (auto.get("usados") or 0) >= conf.get("max", 3) or (auto.get("racha") or 0) >= conf.get("racha_max", MAX_RACHA):
        return "nada", "tope"
    if limite:
        return "nada", "limite"
    if bloqueo_ts and bloqueo_ts > (auto.get("turno_visto") or 0):
        return "nada", "bloqueo"
    motivo = _pantalla_libre(pantalla, motor)
    if motivo:
        return "nada", motivo
    pendiente = auto.get("pendiente")
    if isinstance(pendiente, dict) and pendiente.get("turno_ts") == fts:
        if pendiente.get("actualizado") != estado.get("actualizado"):
            return "nada", "cambio"
        return ("enviar", "") if ahora >= pendiente.get("enviar_en", float("inf")) else ("esperar", "")
    return "programar", ""


def _bloqueo_ts(agente):
    try:
        return os.stat(os.path.join(_carpeta(), agente + ".bloqueo")).st_mtime
    except OSError:
        return None


def _procesar(agente, ahora=None):
    ahora = time.time() if ahora is None else ahora
    estado = _leer_json(config.ruta_estado(agente))
    if not estado:
        return
    conf = efectiva(config.de_agente(agente)["auto_continuar"], estado)
    with _cerrojo:
        auto = _leer_auto(agente)
        previo = json.dumps(auto, sort_keys=True)
        if not conf["activo"]:
            if auto.pop("pendiente", None) is not None:
                _guardar_auto(agente, auto)
            return
        humano = estado.get("ultimo_humano")
        if humano is not None and humano != auto.get("humano_visto"):
            auto.update(usados=0, racha=0, humano_visto=humano)
        head = _head(estado.get("worktree"))
        if head and head != auto.get("head"):
            if auto.get("head"):
                auto["usados"] = 0       # un commit nuevo es avance real
            auto["head"] = head
        ft = estado.get("fin_turno") if isinstance(estado.get("fin_turno"), dict) else {}
        fts = ft.get("ts")
        if isinstance(fts, (int, float)) and fts > (auto.get("turno_visto") or 0) and (
                ft.get("marca") != "sigo" or auto.get("cancelado_turno") == fts):
            auto["turno_visto"] = fts
            auto.pop("pendiente", None)
        elif isinstance(fts, (int, float)) and fts > (auto.get("turno_visto") or 0):
            _avanzar(agente, estado, conf, auto, fts, ahora)
        if json.dumps(auto, sort_keys=True) != previo:
            _guardar_auto(agente, auto)


def _avanzar(agente, estado, conf, auto, fts, ahora):
    wid = _ventana(agente)
    pantalla = _capturar(wid) if wid else None
    motor = (estado.get("config") or {}).get("motor") or "claude"
    limite = config.limite_alcanzado(agente) if motor in config.MOTORES else ""
    accion, motivo = decidir(estado, conf, auto, pantalla, ahora, _bloqueo_ts(agente), limite)
    tope = conf["max"]
    n = (auto.get("usados") or 0) + 1
    if accion == "programar":
        auto["pendiente"] = {"turno_ts": fts, "enviar_en": max(ahora, fts) + _espera(conf), "actualizado": estado.get("actualizado")}
    elif accion == "enviar":
        if retener(agente):
            if _retenido.get(agente) != fts:     # una línea por turno, no una por pasada
                _retenido[agente] = fts
                _registrar(agente, motor, n, tope, "sigo", "espera", "relevo")
            return      # se reintenta en la siguiente pasada, con el pendiente intacto
        # `decidir` acaba de comprobar las condiciones con la pantalla y el estado de este mismo instante.
        enviado = enviar_texto(wid, t("auto_texto", estado.get("idioma"), n=n, max=tope))
        auto.pop("pendiente", None)
        auto["turno_visto"] = fts
        if enviado:
            auto["usados"] = n
            auto["racha"] = (auto.get("racha") or 0) + 1
        _registrar(agente, motor, n, tope, "sigo", "enviado" if enviado else "rechazado", "" if enviado else "envio")
    elif accion == "nada":
        pendiente = auto.pop("pendiente", None)
        if pendiente is None and motivo in TRANSITORIOS:
            return
        auto["turno_visto"] = fts
        if motivo in RECHAZOS:
            auto["rechazo"] = {"turno_ts": fts, "motivo": motivo}
        if pendiente is not None or motivo in RECHAZOS:
            _registrar(agente, motor, n, tope, "sigo", "rechazado", motivo)


def paso(ahora=None):
    """Una pasada del bucle sobre todos los agentes. Un fallo en uno no detiene a los demás."""
    for ruta in sorted(glob.glob(os.path.join(config.HOME_AG, "estado", "*.json"))):
        agente = os.path.basename(ruta)[:-5]
        if not AGENTE_VALIDO.match(agente):
            continue
        try:
            _procesar(agente, ahora)
        except Exception as ex:
            _fallo(agente, ex)


def _fallo(agente, ex):
    texto = f"{type(ex).__name__}: {ex}"[:200]
    if _ultimo_error.get(agente) != texto:       # no repetir el mismo error cada pasada
        _ultimo_error[agente] = texto
        _registrar(agente, "", 0, 0, None, "error", texto)


def bucle():
    """Hilo del panel: `paso()` cada DIXI_TOWER_AUTO_INTERVALO segundos (5 por defecto). Nunca termina por un error."""
    intervalo = max(0.05, _numero("DIXI_TOWER_AUTO_INTERVALO", 5.0))
    while True:
        try:
            paso()
        except Exception as ex:
            _fallo("*", ex)
        time.sleep(intervalo)


def humano(agente):
    """Una persona escribió desde el panel: el contador vuelve a cero y se descarta lo programado."""
    if not AGENTE_VALIDO.match(agente or ""):
        return
    with _cerrojo:
        auto = _leer_auto(agente)
        auto.update(usados=0, racha=0, reinicio_ts=time.time())
        auto.pop("pendiente", None)
        _guardar_auto(agente, auto)


def cancelar(agente):
    """Cancela la continuación del turno actual (no la de los siguientes)."""
    if not AGENTE_VALIDO.match(agente or ""):
        return False
    fts = (_leer_json(config.ruta_estado(agente)).get("fin_turno") or {}).get("ts")
    if not isinstance(fts, (int, float)):
        return False
    with _cerrojo:
        auto = _leer_auto(agente)
        auto["cancelado_turno"] = fts
        auto.pop("pendiente", None)
        _guardar_auto(agente, auto)
    return True


def resumen(agente):
    """Qué mostrar en la interfaz: {"estado", "usados", "max", "segundos"}."""
    ac = efectiva(config.de_agente(agente)["auto_continuar"], _leer_json(config.ruta_estado(agente)))
    r = {"estado": "activo", "usados": 0, "max": ac["max"], "segundos": None}
    if not ac["activo"]:
        r["estado"] = "off"
        return r
    auto = _leer_auto(agente)
    try:
        r["usados"] = int(auto.get("usados") or 0)
    except (TypeError, ValueError):
        r["usados"] = 0
    ft = _leer_json(config.ruta_estado(agente)).get("fin_turno")
    ft = ft if isinstance(ft, dict) else {}
    fts = ft.get("ts")
    if not isinstance(fts, (int, float)):
        return r
    pendiente = auto.get("pendiente")
    if (isinstance(pendiente, dict) and pendiente.get("turno_ts") == fts and auto.get("cancelado_turno") != fts
            and isinstance(pendiente.get("enviar_en"), (int, float)) and pendiente["enviar_en"] > time.time() - 120):
        r.update(estado="pendiente", segundos=max(0, round(pendiente["enviar_en"] - time.time())))
        return r
    rechazo = auto.get("rechazo")
    if isinstance(rechazo, dict) and rechazo.get("turno_ts") == fts and rechazo.get("motivo") in RECHAZOS:
        r["estado"] = rechazo["motivo"]
    elif ft.get("marca") is None:
        r["estado"] = "sin_marca"
    elif ft.get("marca") == "sigo" and r["usados"] >= ac["max"]:
        r["estado"] = "tope"
    return r
