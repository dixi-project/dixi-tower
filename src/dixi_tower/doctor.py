"""Revisa que la máquina tiene lo que Dixi Tower necesita.

  doctor.py [<puerto> [<ruta-del-servicio>]]     (por defecto 4310 y sin servicio)

Sale con 1 si falta algo imprescindible.
"""
import os
import platform
import shutil
import subprocess
import sys
import json
import urllib.error
import urllib.request

import config
from mensajes import idioma
from sistema import en_disco_de_windows, es_wsl

WSL = es_wsl()

ES = idioma() == "es"   # DIXI_TOWER_LANG manda; si no está, el idioma del sistema
T = lambda es, en: es if ES else en
puerto = sys.argv[1] if len(sys.argv) > 1 else "4310"
servicio = sys.argv[2] if len(sys.argv) > 2 else ""
faltan = 0


def linea(ok, texto, detalle="", opcional=False):
    global faltan
    marca = "✓" if ok else ("·" if opcional else "✗")
    if not ok and not opcional:
        faltan += 1
    print(f"  {marca} {texto}" + (f" — {detalle}" if detalle else ""))


def version(*orden):
    try:
        r = subprocess.run(orden, capture_output=True, text=True, timeout=10)
        return (r.stdout or r.stderr).strip().splitlines()[0][:60]
    except Exception:
        return ""


print(T("Requisitos", "Requirements"))
if WSL:
    linea(True, T("Windows con WSL", "Windows with WSL"), os.environ.get("WSL_DISTRO_NAME", "Linux"))
linea(sys.version_info >= (3, 9), f"Python {platform.python_version()}", "" if sys.version_info >= (3, 9) else T("hace falta 3.9 o posterior", "3.9 or later is required"))
for programa in ("bash", "git", "tmux"):
    ruta = shutil.which(programa)
    linea(bool(ruta), programa, ruta or T("no está instalado", "not installed"))

print(T("\nMotores (hace falta al menos uno)", "\nEngines (at least one is required)"))
encontrados = 0
for motor, programa in (("Claude Code", "claude"), ("Codex", "codex")):
    ruta = shutil.which(programa)
    encontrados += bool(ruta)
    linea(bool(ruta), motor, version(programa, "--version") if ruta else T("no está instalado", "not installed"), opcional=True)
for nombre, d in config.motores_propios().items():
    programa = d["comando"].split()[0]
    ruta = shutil.which(programa)
    encontrados += bool(ruta)
    linea(bool(ruta), f"{nombre} ({T('propio', 'custom')})", ruta or T(f"no encuentro «{programa}»", f"cannot find “{programa}”"), opcional=True)
for nombre, d in config.modelos_locales().items():
    # Solo direcciones de este equipo (validadas en config): no sale nada a la red.
    try:
        urllib.request.urlopen(d["url"], timeout=1).close()
        responde = True
    except urllib.error.HTTPError:
        responde = True
    except Exception:
        responde = False
    proveedor = config.PROVEEDORES[d["proveedor"]]["nombre"]
    linea(responde, f"{nombre} ({proveedor} · {d['modelo']})",
          d["url"] if responde else T(f"{proveedor} no responde en {d['url']}", f"{proveedor} is not answering at {d['url']}"),
          opcional=True)
if not encontrados:
    faltan += 1
    print("  ✗ " + T("ningún motor disponible", "no engine available"))

print(T("\nOpcionales", "\nOptional"))
linea(bool(shutil.which("gh")), "gh", T("para que los agentes abran pull requests", "so agents can open pull requests"), opcional=True)
if WSL:
    linea(bool(shutil.which("powershell.exe")), "powershell.exe",
          T("avisos de Windows que abren el panel al hacer clic", "Windows notifications that open the panel on click"), opcional=True)
elif platform.system() == "Linux":
    linea(bool(shutil.which("notify-send")), "notify-send", T("avisos de escritorio (paquete libnotify-bin)", "desktop notifications (libnotify-bin package)"), opcional=True)
if platform.system() == "Darwin":
    linea(bool(shutil.which("terminal-notifier")), "terminal-notifier", T("avisos que abren el panel al hacer clic", "notifications that open the panel on click"), opcional=True)

print(T("\nInstalación", "\nInstallation"))
linea(True, T("Carpeta de datos", "Data folder"), config.HOME_AG + ("" if os.path.isdir(config.HOME_AG) else T(" (se crea al primer uso)", " (created on first use)")))
proyectos = config.carpeta_proyectos()
origen = config.origen_carpeta()
de = {"config": T("Configuración", "settings"), "predeterminada": T("predeterminada", "default")}.get(origen, origen)
if not proyectos:
    linea(True, T("Carpeta de proyectos", "Projects folder"), T("ninguna por defecto (se pide la ruta de cada repositorio)", "none by default (each repository's path is asked for)"), opcional=True)
else:
    linea(os.path.isdir(proyectos), T("Carpeta de proyectos", "Projects folder"), f"{proyectos} ({de})" + ("" if os.path.isdir(proyectos) else T(" — no existe; cámbiala en Configuración › Proyectos", " — missing; change it in Settings › Projects")), opcional=True)
if WSL and proyectos and os.path.isdir(proyectos) and en_disco_de_windows(proyectos):
    linea(False, T("Proyectos dentro de Linux", "Projects inside Linux"),
          T("están en el disco de Windows (/mnt/…), donde git va muy lento; muévelos a ~/projects dentro de WSL",
            "they are on the Windows drive (/mnt/…), where git is very slow; move them to ~/projects inside WSL"), opcional=True)
def duracion(s):
    if s < 120:
        return T(f"{s} s", f"{s} s")
    if s < 7200:
        return T(f"{s // 60} min", f"{s // 60} min")
    return T(f"{s // 3600} h", f"{s // 3600} h")


salud = None
try:
    with urllib.request.urlopen(f"http://127.0.0.1:{puerto}/api/salud", timeout=3) as r:
        salud = json.loads(r.read().decode("utf-8"))
    responde = True
except Exception:
    try:        # un panel anterior a /api/salud, o uno que responde 503
        urllib.request.urlopen(f"http://127.0.0.1:{puerto}/es/lista", timeout=2)
        responde = True
    except Exception:
        responde = False
detalle_panel = f"http://localhost:{puerto}/"
if isinstance(salud, dict) and "activo_s" in salud:
    detalle_panel += T(f" — versión {salud.get('version', '?')}, encendido hace {duracion(int(salud['activo_s']))}",
                       f" — version {salud.get('version', '?')}, up for {duracion(int(salud['activo_s']))}")
linea(responde, T("Panel", "Panel"), detalle_panel if responde else T("no está corriendo: dixi-tower panel", "not running: dixi-tower panel"), opcional=True)
if isinstance(salud, dict) and responde:
    linea(bool(salud.get("supervisado")), T("Autorrevisión", "Self-check"),
          T("si el panel se cuelga, se reinicia solo", "if the panel hangs, it restarts on its own") if salud.get("supervisado")
          else T("el panel no corre como servicio: si se cuelga hay que reiniciarlo a mano (dixi-tower servicio instalar)",
                 "the panel is not running as a service: if it hangs it must be restarted by hand (dixi-tower service install)"),
          opcional=True)
if platform.system() in ("Darwin", "Linux"):   # launchd en macOS; systemd de usuario en Linux y WSL
    linea(os.path.isfile(servicio), T("Servicio (siempre encendido)", "Service (always on)"), "" if os.path.isfile(servicio) else T("dixi-tower servicio instalar", "dixi-tower service install"), opcional=True)

print()
print(T("Todo lo imprescindible está." if not faltan else f"Faltan {faltan} requisitos imprescindibles (✗).",
        "Everything required is in place." if not faltan else f"{faltan} required item(s) missing (✗)."))
sys.exit(1 if faltan else 0)
