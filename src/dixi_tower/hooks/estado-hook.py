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


def _dentro(ruta, base):
    try:
        real, b = os.path.realpath(ruta), os.path.realpath(base)
    except (OSError, ValueError, TypeError):
        return False
    return real.startswith(b + os.sep) and os.path.isdir(real)


def _worktree_de_la_rama(desde, rama, base):
    """Worktree de git que tiene `rama`, si está dentro de `base`; si no, None."""
    if not rama or not desde or not os.path.isdir(desde):
        return None
    try:
        out = subprocess.run(["git", "-C", desde, "worktree", "list", "--porcelain"], capture_output=True,
                             text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    ruta = None
    for linea in out.splitlines():
        if linea.startswith("worktree "):
            ruta = linea[len("worktree "):]
        elif linea == "branch refs/heads/" + rama and ruta and _dentro(ruta, base):
            return ruta
    return None


def carpeta_del_agente(registrada, cwd, rama, home):
    """La carpeta de trabajo la fija el lanzador; el `cwd` del evento es donde está la shell del
    agente (puede haber hecho `cd` a otra parte) y solo vale si no hay ninguna registrada."""
    base = os.path.join(home, "worktrees")
    if isinstance(registrada, str) and registrada:
        if _dentro(registrada, base):
            return registrada
        # Estado dañado por versiones que la pisaban con el cwd: se busca el worktree de la rama.
        reparada = _worktree_de_la_rama(registrada, rama, base) or _worktree_de_la_rama(cwd, rama, base)
        if reparada:
            return reparada
        if os.path.isdir(registrada):
            return registrada
    return cwd or registrada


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
        worktree=carpeta_del_agente(d.get("worktree"), ev.get("cwd"), os.environ.get("DIXI_AGENTE_RAMA", d.get("rama")), home),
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
