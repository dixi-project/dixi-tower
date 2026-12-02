"""Pestaña «Cambios» del panel: lo que el agente cambió frente a la rama base, solo lectura.

  resumen(raiz)       → (código, datos): rama, base, commits de la rama y archivos cambiados
  diff(raiz, ruta)    → (código, datos): diff de un archivo frente a la base

La base es el merge-base de HEAD con la rama por defecto del remoto (origin/HEAD,
origin/main, origin/master) o, sin remoto, con main o master. Los archivos son el diff del
árbol de trabajo frente a esa base (incluye lo que aún no tiene commit) más los archivos
nuevos sin versionar. Nada se escribe: solo se lee con git, dentro del worktree.

Los errores devuelven {"clave": <clave del catálogo>} para que el panel los traduzca.
Compatible con Python 3.9.
"""
import os
import subprocess

MAX_DIFF = 400 * 1024          # lo que se manda de un diff
MAX_ARCHIVOS = 1000
MAX_COMMITS = 200
MAX_NUEVO = 1024 * 1024        # tamaño hasta el que se cuentan las líneas de un archivo nuevo
BASES = ("origin/HEAD", "origin/main", "origin/master", "main", "master")
ENTORNO = dict(os.environ, LC_ALL="C", GIT_OPTIONAL_LOCKS="0", GIT_PAGER="cat", GIT_TERMINAL_PROMPT="0")


def _error(codigo, clave="cb_error"):
    return codigo, {"clave": clave}


def _git(raiz, *args, ok=(0,)):
    """Salida de git (bytes) o None si falla."""
    try:
        r = subprocess.run(["git", "-C", raiz, *args], capture_output=True, timeout=20, env=ENTORNO)
    except (OSError, subprocess.SubprocessError):
        return None
    return r.stdout if r.returncode in ok else None


def _texto(b):
    return (b or b"").decode("utf-8", "replace")


def _base(raiz):
    """(nombre, sha) de la base, o (None, None) si no hay con qué comparar."""
    for ref in BASES:
        if _git(raiz, "rev-parse", "--verify", "-q", ref + "^{commit}") is None:
            continue
        sha = _texto(_git(raiz, "merge-base", "HEAD", ref)).strip()
        if sha:
            return ref, sha
    return None, None


def _ruta_ok(ruta):
    if not isinstance(ruta, str) or not ruta or len(ruta) > 4096 or "\x00" in ruta:
        return False
    if os.path.isabs(ruta) or ruta.startswith("~"):
        return False
    return ".." not in ruta.replace("\\", "/").split("/")


def _no_versionados(raiz):
    return [p for p in _texto(_git(raiz, "ls-files", "--others", "--exclude-standard", "-z")).split("\0") if p]


def _es_binario(ruta):
    try:
        with open(ruta, "rb") as fh:
            return b"\0" in fh.read(8192)
    except OSError:
        return False


def _lineas(ruta):
    try:
        if os.path.getsize(ruta) > MAX_NUEVO:
            return 0
        with open(ruta, "rb") as fh:
            datos = fh.read()
    except OSError:
        return 0
    return datos.count(b"\n") + (1 if datos and not datos.endswith(b"\n") else 0)


def resumen(raiz):
    if not raiz or not os.path.isdir(raiz) or _git(raiz, "rev-parse", "--is-inside-work-tree") is None:
        return _error(404)
    rama = _texto(_git(raiz, "rev-parse", "--abbrev-ref", "HEAD")).strip()
    nombre, base = _base(raiz)
    tiene_head = _git(raiz, "rev-parse", "--verify", "-q", "HEAD") is not None
    contra = base or ("HEAD" if tiene_head else None)

    commits = []
    if base:
        salida = _texto(_git(raiz, "log", f"--max-count={MAX_COMMITS}", "--format=%h%x1f%s", f"{base}..HEAD"))
        commits = [dict(zip(("h", "s"), l.split("\x1f", 1))) for l in salida.splitlines() if "\x1f" in l]

    archivos = {}
    if contra:
        estados = _texto(_git(raiz, "diff", "--no-renames", "--name-status", "-z", contra)).split("\0")
        for i in range(0, len(estados) - 1, 2):
            if estados[i]:
                archivos[estados[i + 1]] = {"ruta": estados[i + 1], "estado": estados[i][0], "mas": 0, "menos": 0,
                                            "pendiente": False, "binario": False}
        for l in _texto(_git(raiz, "diff", "--no-renames", "--numstat", "-z", contra)).split("\0"):
            partes = l.split("\t", 2)
            if len(partes) == 3 and partes[2] in archivos:
                a = archivos[partes[2]]
                if partes[0] == "-":
                    a["binario"] = True
                else:
                    a["mas"], a["menos"] = int(partes[0]), int(partes[1])
    for ruta in _no_versionados(raiz):
        real = os.path.join(raiz, ruta)
        binario = _es_binario(real)
        archivos[ruta] = {"ruta": ruta, "estado": "A", "mas": 0 if binario else _lineas(real), "menos": 0,
                          "pendiente": True, "binario": binario}

    # Pendiente: lo que difiere de HEAD (en el índice o en el árbol de trabajo).
    if tiene_head:
        for ruta in _texto(_git(raiz, "diff", "--no-renames", "--name-only", "-z", "HEAD")).split("\0"):
            if ruta in archivos:
                archivos[ruta]["pendiente"] = True
    else:
        for a in archivos.values():
            a["pendiente"] = True

    lista = sorted(archivos.values(), key=lambda a: a["ruta"])
    return 200, {"rama": rama, "base": nombre, "commits": commits, "archivos": lista[:MAX_ARCHIVOS],
                 "recortado": len(lista) > MAX_ARCHIVOS}


def diff(raiz, ruta):
    if not _ruta_ok(ruta):
        return _error(400)
    if not raiz or not os.path.isdir(raiz):
        return _error(404)
    if ruta in _no_versionados(raiz):
        salida = _git(raiz, "diff", "--no-index", "--", os.devnull, ruta, ok=(0, 1))
    else:
        nombre, base = _base(raiz)
        contra = base or "HEAD"
        salida = _git(raiz, "diff", "--no-renames", contra, "--", ruta)
    if salida is None:
        return _error(400)
    texto = _texto(salida)
    binario = "\nBinary files " in "\n" + texto or "\nGIT binary patch" in texto
    recortado = len(texto.encode("utf-8")) > MAX_DIFF
    if recortado:
        texto = texto.encode("utf-8")[:MAX_DIFF].decode("utf-8", "ignore")
        texto = texto[:texto.rfind("\n") + 1] if "\n" in texto else texto
    return 200, {"ruta": ruta, "texto": "" if binario else texto, "binario": binario, "recortado": recortado}
