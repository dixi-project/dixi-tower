"""Pestaña «Pruebas» del panel: correr las pruebas del proyecto en el worktree del agente.

  detectar(raiz)                      → comando de pruebas según el proyecto, o ""
  comando_guardado(proyecto)          → el que la persona fijó para ese proyecto, o ""
  guardar_comando(proyecto, cmd)      → lo recuerda (una línea, ≤ 500 caracteres)
  correr(agente, raiz, cmd)           → (202, {}) o (409, {"clave": "pb_ocupado"})
  estado(agente)                      → {estado, codigo, comando, inicio, fin, salida}
  detener(agente)                     → (200, {})

Una ejecución por agente, en segundo plano, con `bash -lc` en el worktree y un tope de tiempo.
La salida va a un archivo en la carpeta de datos (`pruebas/<agente>.log`) y el estado a
`pruebas/<agente>.json`, para que se vea aunque el panel se reinicie. Es lo mismo que ejecutar
el comando en la terminal del agente: siempre lo pide la persona con un clic.
Compatible con Python 3.9.
"""
import json
import os
import re
import signal
import subprocess
import threading
import time

from config import HOME_AG

SALIDA_MAX = 12000          # caracteres de salida que se muestran (los últimos)
MAX_SEGUNDOS = 1800         # tope de una ejecución
COMANDO_MAX = 500
_procesos = {}
_detenidas = set()
_candado = threading.Lock()


def _carpeta():
    return os.path.join(HOME_AG, "pruebas")


def ruta_estado(agente):
    return os.path.join(_carpeta(), f"{agente}.json")


def _ruta_log(agente):
    return os.path.join(_carpeta(), f"{agente}.log")


def _leer_json(ruta):
    try:
        with open(ruta, encoding="utf-8") as fh:
            datos = json.load(fh)
        return datos if isinstance(datos, dict) else {}
    except (OSError, ValueError):
        return {}


def _escribir_json(ruta, datos):
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    tmp = ruta + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(datos, fh, ensure_ascii=False)
    os.replace(tmp, ruta)


def _existe(raiz, *partes):
    return os.path.exists(os.path.join(raiz, *partes))


def _script(raiz, archivo):
    datos = _leer_json(os.path.join(raiz, archivo))
    script = ((datos.get("scripts") or {}) if isinstance(datos.get("scripts"), dict) else {}).get("test") or ""
    return isinstance(script, str) and script.strip() and "no test specified" not in script


def detectar(raiz):
    if not raiz or not os.path.isdir(raiz):
        return ""
    if _script(raiz, "package.json"):
        return "npm test"
    try:
        with open(os.path.join(raiz, "Makefile"), encoding="utf-8", errors="replace") as fh:
            if re.search(r"(?m)^test\s*:", fh.read()):
                return "make test"
    except OSError:
        pass
    pruebas_py = any(n.startswith("test_") and n.endswith(".py")
                     for d in (raiz, os.path.join(raiz, "tests")) if os.path.isdir(d) for n in os.listdir(d))
    if _existe(raiz, "pyproject.toml") or _existe(raiz, "pytest.ini") or pruebas_py:
        return "python3 -m pytest"
    if _existe(raiz, "go.mod"):
        return "go test ./..."
    if _existe(raiz, "Cargo.toml"):
        return "cargo test"
    if _script(raiz, "composer.json"):
        return "composer test"
    return ""


def _comando_ok(cmd):
    return isinstance(cmd, str) and cmd.strip() and len(cmd) <= COMANDO_MAX and "\n" not in cmd and "\r" not in cmd and "\x00" not in cmd


def comando_guardado(proyecto):
    valor = _leer_json(os.path.join(_carpeta(), "comandos.json")).get(proyecto)
    return valor if isinstance(valor, str) else ""


def guardar_comando(proyecto, cmd):
    if not _comando_ok(cmd):
        raise ValueError("pb_comando_invalido")
    ruta = os.path.join(_carpeta(), "comandos.json")
    with _candado:
        datos = _leer_json(ruta)
        datos[proyecto] = cmd.strip()
        _escribir_json(ruta, datos)


def _vigilar(agente, proc, datos):
    try:
        proc.wait(timeout=MAX_SEGUNDOS)
        vencida = False
    except subprocess.TimeoutExpired:
        vencida = True
        _matar(proc)
        proc.wait()
    with _candado:
        if agente in _detenidas:
            datos["estado"] = "detenida"
        else:
            datos["estado"] = "ok" if proc.returncode == 0 and not vencida else "fallo"
        datos["codigo"], datos["fin"] = proc.returncode, time.time()
        _escribir_json(ruta_estado(agente), datos)


def _matar(proc):
    for senal in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(proc.pid, senal)
        except (ProcessLookupError, PermissionError):
            return
        try:
            proc.wait(timeout=3)
            return
        except subprocess.TimeoutExpired:
            continue


def correr(agente, raiz, cmd):
    if not _comando_ok(cmd):
        return 400, {"clave": "pb_comando_invalido"}
    if not raiz or not os.path.isdir(raiz):
        return 404, {"clave": "pb_error"}
    with _candado:
        proc = _procesos.get(agente)
        if proc and proc.poll() is None:
            return 409, {"clave": "pb_ocupado"}
        os.makedirs(_carpeta(), exist_ok=True)
        salida = open(_ruta_log(agente), "wb")
        try:
            proc = subprocess.Popen(["bash", "-lc", cmd.strip()], cwd=raiz, stdout=salida, stderr=subprocess.STDOUT,
                                    stdin=subprocess.DEVNULL, start_new_session=True)
        except OSError:
            salida.close()
            return 500, {"clave": "pb_error"}
        finally:
            if not salida.closed:
                salida.close()
        datos = {"estado": "corriendo", "comando": cmd.strip(), "inicio": time.time(), "fin": 0, "codigo": None}
        _escribir_json(ruta_estado(agente), datos)
        _procesos[agente] = proc
        _detenidas.discard(agente)
    threading.Thread(target=_vigilar, args=(agente, proc, dict(datos)), daemon=True).start()
    return 202, {}


def _salida(agente):
    try:
        with open(_ruta_log(agente), "rb") as fh:
            fh.seek(0, os.SEEK_END)
            fh.seek(max(0, fh.tell() - SALIDA_MAX * 4))
            texto = fh.read().decode("utf-8", "replace")
    except OSError:
        return ""
    if len(texto) > SALIDA_MAX:
        texto = texto[-SALIDA_MAX:]
        texto = texto[texto.find("\n") + 1:] if "\n" in texto else texto
    return texto


def estado(agente):
    with _candado:
        datos = _leer_json(ruta_estado(agente))
        if not datos:
            return {"estado": "nada", "codigo": None, "comando": "", "inicio": 0, "fin": 0, "salida": ""}
        if datos.get("estado") == "corriendo" and agente not in _procesos:
            datos.update(estado="interrumpida", fin=time.time())
            _escribir_json(ruta_estado(agente), datos)
    datos["salida"] = _salida(agente)
    return datos


def detener(agente):
    with _candado:
        proc = _procesos.get(agente)
        if not proc or proc.poll() is not None:
            return 200, {}
        _detenidas.add(agente)
    _matar(proc)
    return 200, {}
