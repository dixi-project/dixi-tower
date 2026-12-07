"""Terminal propia de cada agente: una ventana de tmux con una shell en su worktree.

La ventana se llama `~<agente>` (no empieza por el nombre del agente: tmux resuelve
`-t sesion:nombre` por prefijo) y su fuente de verdad es la opcion `@dixi_terminal`.
Se opera siempre por id de ventana (`@N`), nunca por nombre. Sin shell: todo es argv.
"""
import json
import os
import pwd
import subprocess
import unicodedata

import config

COLUMNAS, FILAS = 140, 30
TECLAS = {"Enter", "C-c", "C-d", "Up", "Down"}
MAX_TEXTO = 4000
# Variables que arranque.py exporta al agente: en la terminal activarian los hooks del agente.
VARIABLES_AGENTE = ("DIXI_AGENTE", "DIXI_AGENTE_ID", "DIXI_AGENTE_PROYECTO", "DIXI_AGENTE_MOTOR", "DIXI_AGENTE_TAREA",
                    "DIXI_AGENTE_TITULO", "DIXI_AGENTE_RAMA", "DIXI_AGENTE_BASE", "DIXI_AGENTES_DIR")


class Rechazo(Exception):
    """Motivo (clave del catalogo) por el que no se puede abrir la terminal."""


def _tmux(*args):
    try:
        return subprocess.run(("tmux",) + args, capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return subprocess.CompletedProcess(args, 1, "", "")


def _salida(*args):
    r = _tmux(*args)
    return r.stdout.rstrip("\n") if r.returncode == 0 else ""


def texto_valido(texto):
    """Una sola linea de 1 a 4000 caracteres, sin control, DEL, C1 ni caracteres de formato (U+202E, U+200B...)."""
    if not (isinstance(texto, str) and 0 < len(texto) <= MAX_TEXTO and texto.strip() != ""):
        return False
    try:
        texto.encode("utf-8")
    except UnicodeEncodeError:
        return False
    return not any(ord(c) < 32 or 0x7F <= ord(c) <= 0x9F or unicodedata.category(c) in ("Cf", "Zl", "Zp")
                   for c in texto)


def elegir_shell():
    """`$SHELL` si es absoluto, ejecutable y esta en /etc/shells; si no, la del usuario; si no, bash."""
    try:
        permitidas = {l.strip() for l in open("/etc/shells", encoding="utf-8") if l.strip().startswith("/")}
    except OSError:
        permitidas = None
    candidatas = [os.environ.get("SHELL", "")]
    try:
        candidatas.append(pwd.getpwuid(os.getuid()).pw_shell)
    except (KeyError, OSError):
        pass
    for c in candidatas:
        if c and os.path.isabs(c) and os.path.isfile(c) and os.access(c, os.X_OK) and (permitidas is None or c in permitidas):
            return c
    return "/bin/bash"


def worktree(agente):
    """Ruta real del worktree del agente si existe y esta bajo HOME_AG/worktrees; si no, None."""
    try:
        with open(config.ruta_estado(agente), encoding="utf-8") as f:
            wt = json.load(f).get("worktree")
    except (OSError, ValueError, AttributeError):
        return None
    if not isinstance(wt, str) or not wt:
        return None
    real, base = os.path.realpath(wt), os.path.realpath(os.path.join(config.HOME_AG, "worktrees"))
    if real == base or not real.startswith(base + os.sep) or not os.path.isdir(real):
        return None
    return real


def buscar(ses, agente):
    """Id (`@N`) de la terminal de ESE agente, o None."""
    for linea in _salida("list-windows", "-t", "=" + ses, "-F", "#{window_id}|#{@dixi_terminal}").splitlines():
        wid, _, dueno = linea.partition("|")
        if dueno == agente and wid.startswith("@"):
            return wid
    return None


def ventana_agente(ses, agente):
    """Id de la ventana del propio agente, por nombre EXACTO (tmux resuelve `sesion:nombre` por prefijo)."""
    for linea in _salida("list-windows", "-t", "=" + ses, "-F", "#{window_id}|#{window_name}").splitlines():
        wid, _, nombre = linea.partition("|")
        if nombre == agente and wid.startswith("@"):
            return wid
    return None


def abrir(ses, agente):
    """Abre (o reutiliza) la terminal del agente. Devuelve su id; `Rechazo` si no se puede."""
    existente = buscar(ses, agente)
    if existente:
        return existente
    wt = worktree(agente)
    if wt is None:
        raise Rechazo("p_term_sin_worktree")
    nombre = "~" + agente
    cmd = ["env"] + [x for v in VARIABLES_AGENTE for x in ("-u", v)] + [elegir_shell(), "-l"]
    # tmux guarda el mayor historial de la configuración (el panel muestra a cada agente el suyo).
    # En tmux 3.6 solo vale para ventanas creadas después de fijarlo: sin sesión, una ventana
    # auxiliar la crea y se cierra en cuanto existe la terminal.
    auxiliar = None
    if _tmux("has-session", "-t", "=" + ses).returncode != 0:
        r = _tmux("new-session", "-d", "-P", "-F", "#{window_id}", "-s", ses, "-x", str(COLUMNAS), "-y", str(FILAS),
                  "-n", "_dixi_arranque", "sleep", "60")
        auxiliar = r.stdout.strip() if r.returncode == 0 else None
    _tmux("set-option", "-t", "=" + ses + ":", "history-limit", str(config.historial_tmux()))
    r = _tmux("new-window", "-d", "-P", "-F", "#{window_id}", "-t", "=" + ses + ":", "-n", nombre, "-c", wt, "--", *cmd)
    if auxiliar and auxiliar.startswith("@"):
        _tmux("kill-window", "-t", auxiliar)
    wid = r.stdout.strip() if r.returncode == 0 else ""
    if not wid.startswith("@"):
        raise Rechazo("p_term_no_abre")
    for opcion, valor in (("@dixi_terminal", agente), ("automatic-rename", "off"), ("allow-rename", "off")):
        if _tmux("set-option", "-w", "-t", wid, opcion, valor).returncode != 0:
            _tmux("kill-window", "-t", wid)
            raise Rechazo("p_term_no_abre")
    _tmux("resize-window", "-t", wid, "-x", str(COLUMNAS), "-y", str(FILAS))
    return wid


def cerrar(wid):
    _tmux("kill-window", "-t", wid)


def existe(wid):
    """False solo si tmux responde y la ventana ya no está; ante un fallo de tmux, True."""
    r = _tmux("list-windows", "-a", "-F", "#{window_id}")
    return r.returncode != 0 or wid in r.stdout.split()


def libre(wid):
    """La shell esta quieta: el proceso en primer plano es la propia shell."""
    actual = _salida("display-message", "-p", "-t", wid, "#{pane_current_command}")
    return actual.lstrip("-") == os.path.basename(elegir_shell())


def argumento_literal(texto):
    """tmux toma un argv que termina en `;` como separador de comandos: se escapa para que llegue tal cual."""
    return texto[:-1] + "\\;" if texto.endswith(";") else texto


def enviar_texto(wid, texto):
    """Teclea el texto literal (sin interpretar teclas ni formatos) y pulsa Enter aparte."""
    if _tmux("send-keys", "-t", wid, "-l", "--", argumento_literal(texto)).returncode != 0:
        return False
    return _tmux("send-keys", "-t", wid, "Enter").returncode == 0


def enviar_tecla(wid, tecla):
    return tecla in TECLAS and _tmux("send-keys", "-t", wid, tecla).returncode == 0
