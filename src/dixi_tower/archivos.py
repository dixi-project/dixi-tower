"""Pestaña «Archivos» del panel: árbol, visor y editor del worktree de un agente.

Todo se resuelve dentro de la raíz (el worktree): ni «..», ni rutas absolutas que
salgan, ni enlaces simbólicos que apunten fuera. Se muestran también los archivos
ocultos, porque es el dueño quien mira su propio proyecto desde su panel local.

  resolver(raiz, rel)                 → ruta real dentro de la raíz, o None
  listar(raiz, rel)                   → (código, datos)
  leer(raiz, rel)                     → (código, datos); tipo texto|imagen|pdf|binario|grande
  crudo(raiz, rel)                    → (código, bytes, tipo MIME), solo imagen y pdf
  guardar(raiz, rel, texto, mtime)    → (código, datos); 409 si cambió desde que se leyó

Los errores devuelven {"clave": <clave del catálogo>} para que el panel los traduzca.
Compatible con Python 3.9.
"""
import os
import stat
import tempfile

MAX_TEXTO = 1024 * 1024          # lo que se abre en el editor
MAX_CRUDO = 15 * 1024 * 1024     # lo que se manda a la vista previa (pdf, imagen)
MAX_ENTRADAS = 2000
IMAGENES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif",
            ".webp": "image/webp", ".bmp": "image/bmp", ".ico": "image/x-icon"}
PDF = {".pdf": "application/pdf"}
LENGUAJES = {
    ".py": "python", ".pyw": "python", ".js": "javascript", ".mjs": "javascript", ".cjs": "javascript",
    ".jsx": "javascript", ".ts": "typescript", ".tsx": "typescript", ".json": "json", ".php": "php",
    ".sh": "shell", ".bash": "shell", ".zsh": "shell", ".rb": "ruby", ".go": "go", ".rs": "rust",
    ".java": "java", ".kt": "kotlin", ".swift": "swift", ".c": "c", ".h": "c", ".cpp": "cpp", ".hpp": "cpp",
    ".cs": "csharp", ".sql": "sql", ".html": "html", ".htm": "html", ".xml": "html", ".svg": "html",
    ".css": "css", ".scss": "css", ".yml": "yaml", ".yaml": "yaml", ".toml": "toml", ".ini": "toml",
    ".md": "markdown", ".dart": "dart",
}
NOMBRES = {"Dockerfile": "shell", "Makefile": "shell", ".bashrc": "shell", ".zshrc": "shell"}


def _error(codigo, clave):
    return codigo, {"clave": clave}


def resolver(raiz, rel):
    """Ruta real de `rel` dentro de `raiz`, o None si sale de ella o no es válida."""
    if not isinstance(rel, str) or len(rel) > 4096 or "\x00" in rel:
        return None
    base = os.path.realpath(raiz)
    real = os.path.realpath(os.path.join(base, rel.lstrip("/")) if not os.path.isabs(rel) else rel)
    return real if real == base or real.startswith(base.rstrip(os.sep) + os.sep) else None


def _relativa(raiz, real):
    r = os.path.relpath(real, os.path.realpath(raiz))
    return "" if r == "." else r


def listar(raiz, rel=""):
    real = resolver(raiz, rel or "")
    if real is None:
        return _error(403, "ar_fuera")
    if not os.path.isdir(real):
        return _error(404, "ar_no_existe")
    entradas = []
    try:
        with os.scandir(real) as it:
            for e in it:
                try:
                    es_dir = e.is_dir()
                    tam = 0 if es_dir else e.stat().st_size
                except OSError:
                    es_dir, tam = False, 0
                entradas.append({"n": e.name, "dir": es_dir, "oculto": e.name.startswith("."), "tam": tam})
    except OSError:
        return _error(403, "ar_error")
    entradas.sort(key=lambda e: (not e["dir"], e["n"].lower(), e["n"]))
    return 200, {"ruta": _relativa(raiz, real), "entradas": entradas[:MAX_ENTRADAS],
                 "recortada": len(entradas) > MAX_ENTRADAS}


def _tipo(real):
    ext = os.path.splitext(real)[1].lower()
    if ext in IMAGENES:
        return "imagen", IMAGENES[ext]
    if ext in PDF:
        return "pdf", PDF[ext]
    return None, None


def _lenguaje(real):
    nombre = os.path.basename(real)
    return NOMBRES.get(nombre) or LENGUAJES.get(os.path.splitext(nombre)[1].lower(), "")


def _mtime(st):
    return str(st.st_mtime_ns)


def _como_texto(real, tam):
    """El contenido si es texto UTF-8 y cabe en el editor; si no, None."""
    if tam > MAX_TEXTO:
        return None
    with open(real, "rb") as fh:
        datos = fh.read(MAX_TEXTO + 1)
    if b"\x00" in datos:
        return None
    try:
        return datos.decode("utf-8")
    except UnicodeDecodeError:
        return None


def leer(raiz, rel):
    real = resolver(raiz, rel)
    if real is None:
        return _error(403, "ar_fuera")
    if not os.path.isfile(real):
        return _error(404, "ar_no_existe")
    try:
        st = os.stat(real)
        base = {"ruta": _relativa(raiz, real), "tam": st.st_size, "mtime": _mtime(st)}
        tipo, mime = _tipo(real)
        if tipo:
            return 200, dict(base, tipo=tipo if st.st_size <= MAX_CRUDO else "grande", mime=mime)
        if st.st_size > MAX_TEXTO:
            return 200, dict(base, tipo="grande")
        texto = _como_texto(real, st.st_size)
    except OSError:
        return _error(403, "ar_error")
    if texto is None:
        return 200, dict(base, tipo="binario")
    return 200, dict(base, tipo="texto", contenido=texto, lenguaje=_lenguaje(real), editable=os.access(real, os.W_OK))


def crudo(raiz, rel):
    real = resolver(raiz, rel)
    if real is None:
        return 403, b"", ""
    if not os.path.isfile(real):
        return 404, b"", ""
    tipo, mime = _tipo(real)
    if not tipo:
        return 415, b"", ""
    try:
        if os.path.getsize(real) > MAX_CRUDO:
            return 413, b"", ""
        with open(real, "rb") as fh:
            return 200, fh.read(), mime
    except OSError:
        return 403, b"", ""


def guardar(raiz, rel, texto, mtime):
    """Escribe `texto` si el archivo sigue como cuando se leyó (`mtime`). Solo archivos de
    texto que ya existen; reemplazo atómico que conserva los permisos."""
    real = resolver(raiz, rel)
    if real is None:
        return _error(403, "ar_fuera")
    if not os.path.isfile(real):
        return _error(404, "ar_no_existe")
    if not isinstance(texto, str):
        return _error(400, "ar_error")
    datos = texto.encode("utf-8")
    if len(datos) > MAX_TEXTO:
        return _error(413, "ar_demasiado")
    try:
        st = os.stat(real)
        if _tipo(real)[0] or _como_texto(real, st.st_size) is None:
            return _error(415, "ar_no_texto")
        if str(mtime) != _mtime(st):
            return _error(409, "ar_cambiado")
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".dixi-")
        try:
            with os.fdopen(fd, "wb") as fh:
                fh.write(datos)
            os.chmod(tmp, stat.S_IMODE(st.st_mode))
            os.replace(tmp, real)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        return 200, {"mtime": _mtime(os.stat(real))}
    except OSError:
        return _error(403, "ar_error")
