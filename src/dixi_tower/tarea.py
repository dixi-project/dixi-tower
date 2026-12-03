"""Pestaña Tarea: la ficha de la tarea de un agente, leída de su worktree (solo lectura).

La tarea es la línea `<!-- st:<id> -->` de tasks/TASKS.md. Su ficha es el .md de tasks/ cuyo
título lleva ese mismo comentario o, si no hay, el .md de tasks/ que enlaza la línea. De la ficha
salen la historia de usuario, los criterios de aceptación (casillas) y «terminada cuando».
"""
import glob
import os
import re

FICHA_MAX = 40000
ID_OK = re.compile(r"^[0-9a-f]{4,64}$")
COMENTARIO = re.compile(r"<!--.*?-->", re.S)
LINEA = re.compile(r"^\s*- \[(.)\] (.*)$")
TITULO = re.compile(r"\*\*(.+?)\*\*")
ENLACE = re.compile(r"\]\(([^)\s]+\.md)\)")
CASILLA = re.compile(r"^\s*[-*] \[([ xX])\] (.*)$")
ITEM = re.compile(r"^\s*(?:[-*]|\d+[.)])\s+(.*)$")
SECCIONES = {
    "historia": re.compile(r"^(historia de usuario|user story|história de usuário|récit utilisateur|user story)", re.I),
    "criterios": re.compile(r"^(criterios de aceptaci[oó]n|acceptance criteria|crit[ée]rios de aceita[cç][aã]o|crit[èe]res d.acceptation|akzeptanzkriterien)", re.I),
    "terminada": re.compile(r"^(la historia se considera terminada|terminada cuando|definition of done|done when)", re.I),
}


def _limpio(texto):
    return " ".join(COMENTARIO.sub("", texto).split())


def _dentro(raiz, ruta):
    real, base = os.path.realpath(ruta), os.path.realpath(raiz)
    return real.startswith(base + os.sep) and os.path.isfile(real)


def _leer(ruta):
    try:
        with open(ruta, encoding="utf-8", errors="replace") as f:
            return f.read(FICHA_MAX + 1)
    except OSError:
        return None


def _linea_tarea(raiz, st):
    """({id, titulo, marca}, enlaces .md de la línea) o (None, [])."""
    texto = _leer(os.path.join(raiz, "tasks", "TASKS.md")) or ""
    marca = f"st:{st}"
    for cruda in texto.splitlines():
        m = LINEA.match(cruda)
        if not m or not re.search(r"<!--\s*" + re.escape(marca) + r"\s*-->", cruda):
            continue
        resto = m.group(2)
        t = TITULO.search(resto)
        titulo = t.group(1) if t else _limpio(resto)
        return {"id": st, "titulo": titulo, "marca": m.group(1)}, ENLACE.findall(resto)
    return None, []


def _candidatas(raiz):
    tasks = os.path.join(raiz, "tasks")
    for ruta in sorted(glob.glob(os.path.join(tasks, "**", "*.md"), recursive=True)):
        rel = os.path.relpath(ruta, tasks)
        if rel in ("TASKS.md", "README.md") or rel.split(os.sep)[0] == "templates":
            continue
        if _dentro(raiz, ruta):
            yield ruta


def _buscar_ficha(raiz, st, enlaces):
    comentario = re.compile(r"<!--\s*st:" + re.escape(st) + r"\s*-->")
    for ruta in _candidatas(raiz):
        texto = _leer(ruta) or ""
        primera = next((l for l in texto.splitlines() if l.strip()), "")
        if primera.startswith("#") and comentario.search(primera):
            return ruta
    tasks = os.path.join(raiz, "tasks")
    for enlace in enlaces:
        ruta = os.path.normpath(os.path.join(tasks, enlace))
        if _dentro(tasks, ruta):
            return ruta
    return None


def _analizar(texto):
    titulo, actual = "", None
    partes = {"historia": [], "criterios": [], "terminada": []}
    todas = []
    for linea in texto.splitlines():
        if linea.startswith("# ") and not titulo:
            titulo = _limpio(linea[2:])
            continue
        if linea.startswith("## "):
            nombre = _limpio(linea[3:])
            actual = next((k for k, rx in SECCIONES.items() if rx.match(nombre)), None)
            continue
        c = CASILLA.match(linea)
        if c:
            todas.append({"texto": _limpio(c.group(2)), "hecho": c.group(1) in "xX"})
        if actual == "historia" and linea.strip():
            partes["historia"].append(COMENTARIO.sub("", linea).strip().replace("**", ""))
        elif actual == "criterios" and c:
            partes["criterios"].append(todas[-1])
        elif actual == "terminada":
            i = ITEM.match(linea)
            if i and _limpio(i.group(1)):
                partes["terminada"].append(_limpio(i.group(1)))
    hay_seccion = any(SECCIONES["criterios"].match(_limpio(l[3:])) for l in texto.splitlines() if l.startswith("## "))
    return {"titulo": titulo, "historia": "\n".join(partes["historia"]),
            "criterios": partes["criterios"] if hay_seccion else todas, "terminada": partes["terminada"]}


def ficha(raiz, st):
    """(código, {tarea, ficha}) de la tarea st:<id> en el worktree `raiz`."""
    if not isinstance(st, str) or not ID_OK.match(st):
        return 400, {"clave": "ta_error"}
    if not os.path.isdir(os.path.join(raiz, "tasks")):
        return 200, {"tarea": None, "ficha": None}
    linea, enlaces = _linea_tarea(raiz, st)
    ruta = _buscar_ficha(raiz, st, enlaces)
    if not ruta:
        return 200, {"tarea": linea, "ficha": None}
    texto = _leer(ruta) or ""
    recortado = len(texto) > FICHA_MAX
    texto = texto[:FICHA_MAX]
    datos = _analizar(texto)
    datos.update(ruta=os.path.relpath(os.path.realpath(ruta), os.path.realpath(raiz)).replace(os.sep, "/"),
                 markdown=COMENTARIO.sub("", texto), recortado=recortado)
    return 200, {"tarea": linea, "ficha": datos}
