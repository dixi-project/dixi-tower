"""Revisa la carpeta que se quiere usar como proyecto e inicia git en ella si no lo tiene.

Lo comparten el panel (validación y revisar_ruta) y registro.py (alta del proyecto).
  revisar(ruta, carpeta_de_datos) -> (ruta real, tipo, clave del mensaje, valores)
  iniciar(ruta real, carpeta_de_datos) -> (ok, clave del mensaje, motivo)
`tipo` es «repo» (raíz de un repositorio) o «sin_git». Si hay error, la clave es la
del mensaje del catálogo y `valores` sus parámetros.
"""
import fcntl
import fnmatch
import os
import shutil
import subprocess

import config
from mensajes import t

MAX_ARCHIVOS = 5000
SISTEMA_EXACTAS = {"/", "/tmp", "/var", "/private", "/private/var", "/private/tmp", "/Users", "/home", "/Volumes",
                   "/mnt", "/opt", "/srv", "/Applications", "/Library"}
SISTEMA_ARBOLES = ("/bin", "/sbin", "/usr", "/etc", "/private/etc", "/dev", "/proc", "/sys", "/boot", "/lib",
                   "/lib64", "/run", "/root", "/System")
# Lo que no entra al commit inicial aunque no esté en el .gitignore: secretos y dependencias.
EXCLUIR_DIRS = ("node_modules", ".venv", "venv", "__pycache__", ".aws", ".ssh", ".gnupg")
EXCLUIR_ARCHIVOS = (".env", ".env.*", "*.pem", "*.key", "id_rsa*", "id_ed25519*", ".DS_Store", ".npmrc", ".netrc",
                    ".pypirc", "*.p12", "*.pfx", "*.keystore", "*.jks")
SIN_HOOKS = ("-c", "core.hooksPath=/dev/null")
VARIABLES_GIT = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_COMMON_DIR")


def _dentro(real, base):
    return real == base or real.startswith(base.rstrip(os.sep) + os.sep)


def _recorrer(real):
    """(hay repos dentro, archivos regulares) sin entrar en dependencias; corta al pasar el tope."""
    n = 0
    for actual, dirs, archivos in os.walk(real):
        if actual != real and ".git" in dirs + archivos:
            return True, n
        dirs[:] = [d for d in dirs if d not in EXCLUIR_DIRS]
        for a in archivos:
            if (not any(fnmatch.fnmatch(a, p) for p in EXCLUIR_ARCHIVOS)
                    and os.path.isfile(os.path.join(actual, a)) and not os.path.islink(os.path.join(actual, a))):
                n += 1
        if n > MAX_ARCHIVOS:
            return False, n
    return False, n


def revisar(ruta, home_ag):
    if (not isinstance(ruta, str) or not ruta or len(ruta) > 1024 or not os.path.isabs(ruta)
            or ruta.startswith("-") or any(ord(c) < 32 or ord(c) == 127 for c in ruta)):
        return None, None, "p_ruta_invalida", {}
    real = os.path.realpath(ruta)
    if not os.path.isdir(real):
        return None, None, "p_ruta_no_existe", {}
    datos = os.path.realpath(home_ag)
    if _dentro(real, datos):
        return None, None, "p_ruta_en_datos", {}
    if real == os.path.realpath(os.path.expanduser("~")):
        return None, None, "p_ruta_casa", {}
    if real in SISTEMA_EXACTAS or any(_dentro(real, a) for a in SISTEMA_ARBOLES):
        return None, None, "p_ruta_sistema", {}
    if _dentro(datos, real):
        return None, None, "p_ruta_contiene_datos", {}
    if os.path.lexists(os.path.join(real, ".git")):
        return real, "repo", None, {}
    padre = os.path.dirname(real)
    while True:
        if os.path.lexists(os.path.join(padre, ".git")):
            return None, None, "p_ruta_subcarpeta", {"raiz": padre}
        if padre == os.path.dirname(padre):
            break
        padre = os.path.dirname(padre)
    proyectos = config.carpeta_proyectos()
    if proyectos and os.path.realpath(proyectos) == real:
        return None, None, "p_ruta_carpeta_proyectos", {}
    hay_repos, n = _recorrer(real)
    if hay_repos:
        return None, None, "p_ruta_contiene_repos", {}
    if not os.access(real, os.W_OK | os.X_OK):
        return None, None, "p_ruta_sin_escritura", {}
    if n > MAX_ARCHIVOS:
        return None, None, "p_ruta_grande", {"n": MAX_ARCHIVOS}
    return real, "sin_git", None, {"archivos": n}


def _entorno():
    return {k: v for k, v in os.environ.items() if k not in VARIABLES_GIT}


def _git(real, *args):
    return subprocess.run(["git", *SIN_HOOKS, *args], cwd=real, env=_entorno(), capture_output=True, text=True, timeout=300)


def _motivo(r):
    lineas = [l.strip() for l in (r.stderr + "\n" + r.stdout).splitlines() if l.strip()]
    return (lineas[-1] if lineas else f"git {r.returncode}")[:200]


def _identidad(real):
    """Opciones -c con la identidad neutra, solo para lo que el usuario no tiene configurado."""
    env = os.environ
    opciones = []
    for campo, nombre, valor, variables in (("user.name", "user.name", "Dixi Tower", ("GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME")),
                                            ("user.email", "user.email", "dixi-tower@example.invalid", ("GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"))):
        if _git(real, "config", "--get", campo).stdout.strip() or all(env.get(v) for v in variables):
            continue
        if campo == "user.email" and env.get("EMAIL"):
            continue
        opciones += ["-c", f"{nombre}={valor}"]
    return opciones


def iniciar(real, home_ag):
    """git init + commit inicial con lo que haya en la carpeta. Si algo falla tras
    el init, borra el .git que acaba de crear y deja los archivos intactos."""
    run = os.path.join(home_ag, "run")
    os.makedirs(run, exist_ok=True)
    punto_git = os.path.join(real, ".git")
    with open(os.path.join(run, "iniciar-git.lock"), "a") as cerrojo:
        fcntl.flock(cerrojo, fcntl.LOCK_EX)
        try:
            os.mkdir(punto_git)         # atómico: solo borramos al deshacer un .git que creamos nosotros
        except FileExistsError:
            return True, None, ""       # otro lanzamiento simultáneo ya la inició
        except OSError as ex:
            return False, "p_git_init_fallo", str(ex)[:200]
        try:
            rama = _git(real, "config", "--get", "init.defaultBranch").stdout.strip() or "main"
            r = _git(real, "init", "-q", f"--initial-branch={rama}")
            if r.returncode == 0:
                info = os.path.join(punto_git, "info")
                os.makedirs(info, exist_ok=True)
                with open(os.path.join(info, "exclude"), "a", encoding="utf-8") as fh:
                    fh.write("\n".join(list(EXCLUIR_ARCHIVOS) + [d + "/" for d in EXCLUIR_DIRS]) + "\n")
                # Los pathspecs de exclusión ganan sobre un «!patrón» del .gitignore del usuario.
                r = _git(real, "add", "-A", "--", ".",
                         *[f":(exclude,glob)**/{p}" for p in EXCLUIR_ARCHIVOS],
                         *[f":(exclude,glob)**/{d}/**" for d in EXCLUIR_DIRS])
            if r.returncode == 0:
                r = _git(real, *_identidad(real), "commit", "-q", "--allow-empty",
                         "--no-verify", "-m", t("commit_inicial"))
            if r.returncode == 0:
                return True, None, ""
            motivo = _motivo(r)
        except (OSError, subprocess.SubprocessError) as ex:
            motivo = str(ex)[:200]
        if os.path.isdir(punto_git) and not os.path.islink(punto_git):
            shutil.rmtree(punto_git, ignore_errors=True)
        return False, "p_git_init_fallo", motivo
