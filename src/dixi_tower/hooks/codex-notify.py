"""Aviso de fin de turno de un agente que corre con Codex.

Codex lo ejecuta (clave `notify`) al terminar cada turno, con un JSON como último
argumento: {"type": "agent-turn-complete", "thread-id": …, "last-assistant-message": …}.
Aquí se anota en el estado del agente y se avisa por macOS.

  codex-notify.py <agente> <carpeta-de-la-torre> <json>
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time


def modelo_del_historial(hilo, sesiones):
    """Último `turn_context.model` del historial del hilo, o "" si no hay."""
    if not hilo:
        return ""
    archivos = glob.glob(os.path.join(sesiones, "**", f"rollout-*{hilo}.jsonl"), recursive=True)
    if not archivos:
        return ""
    modelo = ""
    with open(archivos[0], encoding="utf-8", errors="replace") as fh:
        for linea in fh:
            if '"turn_context"' not in linea:
                continue
            try:
                m = (json.loads(linea).get("payload") or {}).get("model")
            except ValueError:
                continue
            if isinstance(m, str) and m:
                modelo = m
    return modelo


def guardar_modelo(home, agente, hilo, sesiones):
    # Respaldo: el panel saca el modelo del pie de Codex; aquí no se pisa si ya lo dio.
    ruta = os.path.join(home, "uso", f"{agente}.json")
    try:
        uso = json.load(open(ruta, encoding="utf-8"))
        if not isinstance(uso, dict):
            uso = {}
    except Exception:
        uso = {}
    if uso.get("modelo") and uso.get("motor") == "codex":
        return
    modelo = modelo_del_historial(hilo, sesiones)
    if not modelo:
        return
    uso.update(modelo=modelo, motor="codex")
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    with open(ruta + ".tmp", "w", encoding="utf-8") as fh:
        json.dump(uso, fh)
    os.replace(ruta + ".tmp", ruta)


MARCA = re.compile(r"\[\[dixi:(terminado|pregunta|bloqueado|sigo)\]\]")


def marca_fin(mensaje):
    """Marcador de estado de la última línea no vacía del mensaje completo, o None."""
    lineas = [l for l in (mensaje or "").splitlines() if l.strip()]
    m = MARCA.fullmatch(lineas[-1].strip()) if lineas else None
    return m.group(1) if m else None


def main():
    agente, home = sys.argv[1], sys.argv[2]
    try:
        ev = json.loads(sys.argv[-1])
    except Exception:
        ev = {}
    if ev.get("type") not in (None, "agent-turn-complete"):
        return
    mensaje = ev.get("last-assistant-message") or ""
    try:
        interno = json.loads(mensaje)
    except ValueError:
        interno = None
    if isinstance(interno, dict) and "title" in interno:
        return                        # hilo interno de Codex que pone título a la conversación
    hilo = ev.get("thread-id") or ""
    codex_home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
    sesiones = os.path.join(codex_home, "sessions")
    # Solo es la conversación principal si Codex guardó su historial con ese id.
    hilo_valido = bool(hilo) and (not os.path.isdir(sesiones) or
                                  bool(glob.glob(os.path.join(sesiones, "**", f"rollout-*{hilo}.jsonl"), recursive=True)))
    ruta = os.path.join(home, "estado", f"{agente}.json")
    try:
        d = json.load(open(ruta, encoding="utf-8"))
    except Exception:
        return
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    sys.path.insert(1, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    from mensajes import t
    d.update(estado="en_pausa", actualizado=time.time(), motor_sesion="codex",
             detalle=(mensaje or t("aviso_fin"))[-300:],
             fin_turno={"ts": time.time(), "marca": marca_fin(mensaje)})
    if hilo_valido:
        d["session_id"] = hilo
    with open(ruta + ".tmp", "w", encoding="utf-8") as fh:
        json.dump(d, fh, ensure_ascii=False, indent=1)
    os.replace(ruta + ".tmp", ruta)

    try:
        guardar_modelo(home, agente, hilo, sesiones)
    except Exception:
        pass

    if (os.environ.get("DIXI_TOWER_NOTIFY") or os.environ.get("DIXI_AGENTES_AVISOS") or "1") == "0":
        return
    from avisos import avisar_escritorio
    avisar_escritorio(t("aviso_titulo", ag=agente), t("aviso_fin"), agente, home)


try:
    main()
except Exception:
    pass
