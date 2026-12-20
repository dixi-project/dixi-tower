"""Issues de GitHub como encargos: el diálogo «Nuevo agente» los lista y arma el encargo.

  listar(raiz)                     → (código, {"issues": [{"numero", "titulo"}]})
  encargo(raiz, numero, plantilla) → (código, texto): primera línea «Issue #N: título», de la que
                                     sale la rama; luego la plantilla del catálogo con {n},
                                     {titulo}, {url} y {cuerpo}

Todo va por la CLI de GitHub (`gh`) desde la carpeta del proyecto, con la sesión que ya tenga la
persona, y solo lee. El cuerpo del issue lo escribe cualquiera que pueda abrirlo: la plantilla
lo presenta como dato, no como instrucciones. Los errores devuelven {"clave": <clave del
catálogo>} para que el panel los traduzca. Compatible con Python 3.9.
"""
import json
import re
import shutil
import subprocess

LIMITE = 50          # issues que se listan
TITULO_MAX = 200
TEXTO_MAX = 7000     # el panel admite hasta 8000 caracteres de encargo; deja sitio a la persona
MARCA = re.compile(r"\{(n|titulo|url|cuerpo)\}")


def _gh(raiz, *args, espera=20):
    if not shutil.which("gh"):
        return None, (503, {"clave": "pr_sin_gh"})
    try:
        r = subprocess.run(["gh", *args], cwd=raiz, capture_output=True, text=True, timeout=espera)
    except (OSError, subprocess.SubprocessError):
        return None, (502, {"clave": "issues_error"})
    if r.returncode != 0:
        return None, (502, {"clave": "issues_error"})
    try:
        return json.loads(r.stdout), None
    except ValueError:
        return None, (502, {"clave": "issues_error"})


def _limpio(texto, largo):
    texto = "".join(ch for ch in str(texto or "") if ch in "\n\t" or ord(ch) >= 32)
    return texto[:largo]


def listar(raiz):
    datos, error = _gh(raiz, "issue", "list", "--state", "open", "--limit", str(LIMITE), "--json", "number,title")
    if error:
        return error
    issues = [{"numero": i["number"], "titulo": " ".join(_limpio(i.get("title"), TITULO_MAX).split())}
              for i in datos if isinstance(i, dict) and isinstance(i.get("number"), int)]
    return 200, {"issues": issues}


def encargo(raiz, numero, plantilla):
    if isinstance(numero, bool) or not isinstance(numero, int) or numero < 1:
        return 400, {"clave": "issues_error"}
    datos, error = _gh(raiz, "issue", "view", str(numero), "--json", "number,title,body,url,state")
    if error:
        return error
    if not isinstance(datos, dict) or datos.get("number") != numero:
        return 502, {"clave": "issues_error"}
    if (datos.get("state") or "").upper() != "OPEN":
        return 409, {"clave": "issues_cerrado"}
    titulo = " ".join(_limpio(datos.get("title"), TITULO_MAX).split())
    url = _limpio(datos.get("url"), 300)
    cuerpo = _limpio(datos.get("body"), 100000).strip()
    valores = {"n": str(numero), "titulo": titulo, "url": url, "cuerpo": ""}
    # Una sola pasada: un título con «{cuerpo}» no se rellena dos veces.
    rellenar = lambda v: MARCA.sub(lambda m: v[m.group(1)], plantilla)
    hueco = max(0, TEXTO_MAX - len(f"Issue #{numero}: {titulo}\n\n") - len(rellenar(valores)))
    if len(cuerpo) > hueco:
        cuerpo = cuerpo[:max(0, hueco - 1)] + "…"
    valores["cuerpo"] = cuerpo
    return 200, f"Issue #{numero}: {titulo}\n\n" + rellenar(valores)
