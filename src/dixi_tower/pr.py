"""Pestaña «PR y CI» del panel: el pull request de la rama del agente, sus checks y comentarios.

  estado(raiz, numero)    → (código, {"pr": {...} | None}): el PR `numero`, o sin él el de la rama
  lista(raiz)             → (código, {"prs": [...]}): los PR abiertos del repositorio, primero los
                            que piden atención (checks en rojo, conflictos o cambios pedidos)
  log_fallo(raiz, url)    → (código, {"log", "recortado"}): las últimas líneas de un job fallido
  integrar(raiz, numero)  → (código, {"integrado", "numero", "metodo"}): lo pide la persona con el
                            botón «Integrar PR»; nunca un agente (la guardia le niega el token)

Todo va por la CLI de GitHub (`gh`) desde el worktree del agente, con la sesión que ya tenga
la persona. Aparte de integrar, solo lee: no comenta ni relanza nada. Los errores devuelven
{"clave": <clave del catálogo>} para que el panel los traduzca. Compatible con Python 3.9.
"""
import json
import os
import re
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor

LOG_MAX = 5000          # caracteres del log que se muestran o se pasan al agente (los últimos)
CUERPO_MAX = 600        # caracteres de cada comentario
COMENTARIOS_MAX = 10
CAMPOS = ("number,title,state,url,isDraft,mergeable,reviewDecision,headRefName,baseRefName,"
          "statusCheckRollup,comments,reviews")
JOB = re.compile(r"^https://github\.com/[\w.-]+/[\w.-]+/actions/runs/(\d+)/job/(\d+)$")
HORA = re.compile(r"^\d{4}-\d\d-\d\dT[\d:.]+Z ?")
FALLO = {"FAILURE", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED", "ERROR"}
ORDEN = ("fallo", "curso", "ok", "cancelado", "omitido", "neutro")
LISTA_MAX = 30
LISTA_CAMPOS = "number,title,headRefName,isDraft,mergeable,reviewDecision,statusCheckRollup"


def _gh(raiz, *args, espera=30):
    if not shutil.which("gh"):
        return None, "sin_gh"
    try:
        r = subprocess.run(["gh", *args], cwd=raiz, capture_output=True, text=True, timeout=espera)
    except (OSError, subprocess.SubprocessError):
        return None, "error"
    if r.returncode != 0:
        # Sin PR en la rama, o el worktree en HEAD separado (no hay rama de la que buscar PR).
        err = r.stderr.lower()
        return None, "sin_pr" if "no pull requests found" in err or "not on any branch" in err else "error"
    return r.stdout, None


def _estado_check(c):
    if c.get("__typename") == "StatusContext" or "context" in c:
        s = (c.get("state") or "").upper()
        return "fallo" if s in FALLO else "curso" if s in ("PENDING", "EXPECTED") else "ok" if s == "SUCCESS" else "neutro"
    if (c.get("status") or "").upper() != "COMPLETED":
        return "curso"
    s = (c.get("conclusion") or "").upper()
    return {"SUCCESS": "ok", "CANCELLED": "cancelado", "SKIPPED": "omitido", "NEUTRAL": "neutro"}.get(
        s, "fallo" if s in FALLO else "neutro")


def _checks(lista):
    grupos = {}
    for c in lista or []:
        nombre = c.get("name") or c.get("context") or "?"
        url = c.get("detailsUrl") or c.get("targetUrl") or ""
        grupos.setdefault(nombre, []).append({"nombre": nombre, "flujo": c.get("workflowName") or "",
                                              "estado": _estado_check(c), "url": url})
    salida = []
    for nombre, varios in grupos.items():
        mejor = min(varios, key=lambda x: ORDEN.index(x["estado"]))   # fallo antes que en curso, y este antes que ok
        mejor["log"] = mejor["estado"] == "fallo" and bool(JOB.match(mejor["url"]))
        salida.append(mejor)
    return sorted(salida, key=lambda x: (ORDEN.index(x["estado"]), x["nombre"].lower()))


def _comentarios(datos):
    lista = []
    for c in datos.get("comments") or []:
        lista.append({"autor": (c.get("author") or {}).get("login") or "?", "cuerpo": (c.get("body") or "")[:CUERPO_MAX],
                      "fecha": c.get("createdAt") or "", "tipo": "comentario", "veredicto": ""})
    for r in datos.get("reviews") or []:
        if not (r.get("body") or "").strip() and r.get("state") == "COMMENTED":
            continue
        lista.append({"autor": (r.get("author") or {}).get("login") or "?", "cuerpo": (r.get("body") or "")[:CUERPO_MAX],
                      "fecha": r.get("submittedAt") or "", "tipo": "revision", "veredicto": r.get("state") or ""})
    return sorted(lista, key=lambda x: x["fecha"])[-COMENTARIOS_MAX:]


def _numero_ok(numero):
    return type(numero) is int and numero > 0


def lista(raiz):
    salida, error = _gh(raiz, "pr", "list", "--state", "open", "--limit", str(LISTA_MAX), "--json", LISTA_CAMPOS)
    if error == "sin_gh":
        return 503, {"clave": "pr_sin_gh"}
    try:
        datos = json.loads(salida) if not error else None
    except ValueError:
        datos = None
    if not isinstance(datos, list):
        return 502, {"clave": "pr_error"}
    try:
        r = subprocess.run(["git", "-C", raiz, "branch", "--show-current"], capture_output=True, text=True, timeout=10)
        rama_propia = r.stdout.strip() if r.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        rama_propia = ""
    prs = []
    for d in datos:
        if not isinstance(d, dict) or not _numero_ok(d.get("number")):
            continue
        cuenta = {"fallo": 0, "curso": 0, "ok": 0}
        for c in _checks(d.get("statusCheckRollup")):
            if c["estado"] in cuenta:
                cuenta[c["estado"]] += 1
        conflictos = d.get("mergeable") == "CONFLICTING"
        revision = d.get("reviewDecision") or ""
        rama = d.get("headRefName") or ""
        prs.append({"numero": d["number"], "titulo": d.get("title") or "", "rama": rama,
                    "borrador": bool(d.get("isDraft")), "conflictos": conflictos, "revision": revision,
                    "checks": cuenta, "atencion": bool(cuenta["fallo"] or conflictos or revision == "CHANGES_REQUESTED"),
                    "propio": bool(rama_propia) and rama == rama_propia})
    prs.sort(key=lambda x: (not x["atencion"], not x["propio"], -x["numero"]))
    return 200, {"prs": prs}


def _git(raiz, *args):
    try:
        r = subprocess.run(["git", "-C", raiz, *args], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return ""
    return r.stdout.strip() if r.returncode == 0 else ""


def _repo(raiz):
    """(clave, nombre) del repositorio de un worktree: por la URL de origin, o por su carpeta común de git."""
    url = _git(raiz, "remote", "get-url", "origin")
    if url:
        limpia = re.sub(r"\.git$", "", url.strip().rstrip("/")).lower()
        partes = re.split(r"[/:]", limpia)
        nombre = "/".join(partes[-2:]) if len(partes) >= 2 else limpia
        return "url:" + re.sub(r"^[a-z+]+://|^[^@]+@", "", limpia).replace(":", "/"), nombre
    comun = _git(raiz, "rev-parse", "--path-format=absolute", "--git-common-dir") or raiz
    comun = os.path.realpath(comun)
    base = os.path.dirname(comun) if os.path.basename(comun) == ".git" else comun
    return "dir:" + comun, os.path.basename(base)


def lista_todos(raices):
    """PR abiertos de cada repositorio con algún agente: una llamada a gh por repositorio. Cada PR
    dice por qué agente se atiende: el de su rama, si no el primero del repositorio."""
    if not raices:
        return 200, {"repos": []}
    if not shutil.which("gh"):
        return 503, {"clave": "pr_sin_gh"}
    grupos = {}
    for agente in sorted(raices):
        clave, nombre = _repo(raices[agente])
        g = grupos.setdefault(clave, {"repo": nombre, "agentes": []})
        g["agentes"].append(agente)
    for g in grupos.values():
        g["ramas"] = {_git(raices[a], "branch", "--show-current"): a for a in reversed(g["agentes"])}
        g["ramas"].pop("", None)

    def uno(g):
        principal = g["agentes"][0]
        codigo, res = lista(raices[principal])
        if codigo != 200:
            return {"repo": g["repo"], "agente": principal, "clave": res.get("clave") or "pr_error"}
        prs = res["prs"]
        for x in prs:
            x["agente"] = g["ramas"].get(x["rama"], principal)
            x["propio"] = x["rama"] in g["ramas"]
        prs.sort(key=lambda x: (not x["atencion"], not x["propio"], -x["numero"]))
        return {"repo": g["repo"], "agente": principal, "prs": prs}

    with ThreadPoolExecutor(max_workers=6) as ex:
        repos = list(ex.map(uno, grupos.values()))
    repos.sort(key=lambda r: (not any(x["atencion"] for x in r.get("prs", [])), r["repo"].lower()))
    return 200, {"repos": repos}


def estado(raiz, numero=None):
    if numero is not None and not _numero_ok(numero):
        return 400, {"clave": "pr_error"}
    salida, error = _gh(raiz, "pr", "view", *([str(numero)] if numero is not None else []), "--json", CAMPOS)
    if error == "sin_gh":
        return 503, {"clave": "pr_sin_gh"}
    if error == "sin_pr":
        return 200, {"pr": None}
    if error:
        return 502, {"clave": "pr_error"}
    try:
        d = json.loads(salida)
    except ValueError:
        return 502, {"clave": "pr_error"}
    return 200, {"pr": {
        "numero": d.get("number"), "titulo": d.get("title") or "", "estado": d.get("state") or "",
        "borrador": bool(d.get("isDraft")), "url": d.get("url") or "", "conflictos": d.get("mergeable") == "CONFLICTING",
        "revision": d.get("reviewDecision") or "", "rama": d.get("headRefName") or "", "base": d.get("baseRefName") or "",
        "checks": _checks(d.get("statusCheckRollup")), "comentarios": _comentarios(d)}}


def log_fallo(raiz, url):
    m = JOB.match(url) if isinstance(url, str) else None
    if not m:
        return 400, {"clave": "pr_sin_log"}
    salida, error = _gh(raiz, "run", "view", m.group(1), "--job", m.group(2), "--log-failed", espera=90)
    if error == "sin_gh":
        return 503, {"clave": "pr_sin_gh"}
    if error:
        return 502, {"clave": "pr_sin_log"}
    lineas = [HORA.sub("", l.split("\t", 2)[-1]) for l in salida.splitlines()]
    texto = "\n".join(lineas).strip("\n")
    recortado = len(texto) > LOG_MAX
    if recortado:
        texto = texto[-LOG_MAX:]
        texto = texto[texto.find("\n") + 1:] if "\n" in texto else texto
    return 200, {"log": texto, "recortado": recortado}


DETALLE_MAX = 300       # caracteres del motivo que da GitHub al rechazar la integración
METODOS = (("mergeCommitAllowed", "merge"), ("squashMergeAllowed", "squash"), ("rebaseMergeAllowed", "rebase"))


def integrar(raiz, numero):
    """Integra el PR `numero` (el de la rama del agente u otro de la lista de abiertos) si está
    abierto, no es borrador y no tiene conflictos. Usa el primer método que admita el repositorio (merge, squash, rebase) y
    deja que las reglas de GitHub (checks requeridos, revisiones) decidan: nunca --admin ni --auto.
    No borra la rama: su worktree sigue abierto y la limpieza es del agente."""
    if type(numero) is not int or numero <= 0:
        return 400, {"clave": "pr_error"}
    salida, error = _gh(raiz, "pr", "view", str(numero), "--json", "number,state,isDraft,mergeable")
    if error == "sin_gh":
        return 503, {"clave": "pr_sin_gh"}
    try:
        d = json.loads(salida) if not error else None
    except ValueError:
        d = None
    if not isinstance(d, dict):
        return 502, {"clave": "pr_error"}
    if d.get("number") != numero:
        return 409, {"clave": "pr_cambio"}
    if d.get("state") != "OPEN":
        return 409, {"clave": "pr_no_abierto"}
    if d.get("isDraft"):
        return 409, {"clave": "pr_es_borrador"}
    if d.get("mergeable") == "CONFLICTING":
        return 409, {"clave": "pr_con_conflictos"}
    salida, error = _gh(raiz, "repo", "view", "--json", ",".join(c for c, _ in METODOS))
    try:
        permitidos = json.loads(salida) if not error else {}
    except ValueError:
        permitidos = {}
    metodo = next((m for c, m in METODOS if permitidos.get(c)), "merge")
    try:
        r = subprocess.run(["gh", "pr", "merge", str(numero), "--" + metodo], cwd=raiz,
                           capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.SubprocessError):
        return 502, {"clave": "pr_no_integrado", "detalle": ""}
    if r.returncode != 0:
        lineas = [l.strip() for l in (r.stderr or r.stdout or "").splitlines() if l.strip()]
        return 502, {"clave": "pr_no_integrado", "detalle": (lineas[-1] if lineas else "")[:DETALLE_MAX]}
    return 200, {"integrado": True, "numero": numero, "metodo": metodo}
