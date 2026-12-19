"""Hook de estado de un agente local.

Escribe ~/.agentes/estado/<proyecto>.json en cada evento de la sesión para que
la torre sepa qué hace el agente sin depender de lo que el modelo diga.
Nunca bloquea: ante cualquier error sale con 0.
"""
import json
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(1, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from avisos import avisar_escritorio  # noqa: E402
from mensajes import t  # noqa: E402


MARCA = re.compile(r"\[\[dixi:(terminado|pregunta|bloqueado|sigo)\]\]")


def marca_fin(mensaje):
    """Marcador de estado de la última línea no vacía del mensaje completo, o None."""
    lineas = [l for l in (mensaje or "").splitlines() if l.strip()]
    m = MARCA.fullmatch(lineas[-1].strip()) if lineas else None
    return m.group(1) if m else None


def main():
    proyecto = os.environ.get("DIXI_AGENTE_PROYECTO")
    if not proyecto:
        return
    # Nombre del agente: igual al proyecto, o <proyecto>@N si hay varios a la vez.
    agente = os.environ.get("DIXI_AGENTE_ID") or proyecto
    try:
        ev = json.load(sys.stdin)
    except Exception:
        ev = {}
    nombre = ev.get("hook_event_name", "")
    home = os.environ.get("DIXI_AGENTES_HOME", os.path.expanduser("~/.agentes"))
    ruta = os.path.join(home, "estado", f"{agente}.json")
    try:
        d = json.load(open(ruta))
    except Exception:
        d = {}

    avisar = None
    if nombre == "SessionStart" and ev.get("source") == "compact" and d.get("estado") in ("en_pausa", "te_necesita"):
        # Compactar en reposo (idleCompaction) no es trabajo: con «trabajando» y sin el `Stop` que lo
        # devuelva, el agente parecería ocupado y no le llegaría el relevo de la terminal.
        return
    if nombre in ("SessionStart", "UserPromptSubmit"):
        d["estado"] = "trabajando"
        # El «continúa» automático de la torre no cuenta como intervención de la persona.
        if nombre == "UserPromptSubmit" and not str(ev.get("prompt") or "").startswith("[Dixi Tower · auto"):
            d["ultimo_humano"] = time.time()
    elif nombre == "PostToolUse":
        d["estado"] = "trabajando"
        entrada = ev.get("tool_input") or {}
        pista = entrada.get("command") or entrada.get("file_path") or entrada.get("description") or ""
        d["detalle"] = f"{ev.get('tool_name', '')}: {str(pista)[:200]}"
    elif nombre == "Stop":
        d["estado"] = "en_pausa"
        d["detalle"] = (ev.get("last_assistant_message") or t("aviso_fin"))[-300:]
        d["fin_turno"] = {"ts": time.time(), "marca": marca_fin(ev.get("last_assistant_message"))}
        avisar = t("aviso_fin")
    elif nombre == "Notification":
        msg = ev.get("message", "")
        if "waiting for your input" in msg:
            return      # no es un cambio: reescribir `actualizado` cancelaría la gracia de auto-continuar
        d["estado"] = "te_necesita"
        d["detalle"] = msg[:300]
        avisar = msg[:120] or t("aviso_necesita")
    elif nombre == "SessionEnd":
        d["estado"] = "cerrado"
    else:
        return

    d.update(
        agente=agente,
        proyecto=proyecto,
        tarea=os.environ.get("DIXI_AGENTE_TAREA", d.get("tarea")),
        titulo=os.environ.get("DIXI_AGENTE_TITULO", d.get("titulo")),
        rama=os.environ.get("DIXI_AGENTE_RAMA", d.get("rama")),
        worktree=ev.get("cwd") or d.get("worktree"),
        session_id=ev.get("session_id"),
        actualizado=time.time(),
    )
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    tmp = ruta + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(d, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, ruta)

    if avisar:
        if (os.environ.get("DIXI_TOWER_NOTIFY") or os.environ.get("DIXI_AGENTES_AVISOS") or "1") == "0":
            return
        avisar_escritorio(t("aviso_titulo", ag=agente), avisar, agente, home)


try:
    main()
except Exception:
    pass
sys.exit(0)
