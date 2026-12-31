#!/usr/bin/env python3
"""Panel local de Dixi Tower.

Servidor en 127.0.0.1 que muestra, renderizado en el servidor, el estado y la
consola de cada agente (archivos ~/.agentes/estado/*.json, git y tmux) y permite
escribirles, mandarles teclas y detenerlos.

  python3 panel.py [puerto]        →  http://localhost:4310/

Rutas: /  (redirige al idioma del navegador) · /es/ · /en/ · fragmentos /<idioma>/lista,
/<idioma>/agente/<proyecto> y /<idioma>/terminal/<proyecto> · POST /api/accion.

Seguridad: solo escucha en 127.0.0.1, exige que la cabecera Host sea local
(contra DNS rebinding) y, para escribir, un token aleatorio por arranque que
solo conoce la página servida (contra peticiones de otros sitios). El token se
conserva en ~/.agentes/panel.token entre reinicios.
"""
import glob
import html
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import threading
import unicodedata
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote

import archivos
import avisos_app
import cambios
import celular
import issues
import pr
import pruebas
import tarea
import auto
import carpeta as revision
import config
import propuestos
import puerta
import qr
import relevo
import salud
import cola
import shell
from mensajes import IDIOMAS, t as tr

auto.retener = relevo.listo

DIR = os.path.dirname(os.path.abspath(__file__))
HOME_AG = config.HOME_AG
REGISTRO = os.environ.get("DIXI_AGENTES_REGISTRO", os.path.join(HOME_AG, "proyectos.json"))


def sesion():
    """Sesión tmux de los agentes. Se llama `dixi-tower`; si aún vive una sesión
    `agentes` de antes del cambio de nombre, se sigue usando esa."""
    fija = config.entorno("DIXI_TOWER_SESSION", "DIXI_AGENTES_SESION")
    if fija:
        return fija
    vivas = sh("tmux", "list-sessions", "-F", "#S").splitlines()
    return "agentes" if "agentes" in vivas and "dixi-tower" not in vivas else "dixi-tower"


def nombre_motor(t, motor):
    local = config.modelos_locales().get(motor)
    if local:
        return " · ".join((t.get("motor_" + local["motor"], local["motor"]),
                           config.PROVEEDORES[local["proveedor"]]["nombre"], local["modelo"]))
    return t.get("motor_" + motor, motor)


MODELO_VALIDO = re.compile(r"^[\w .:/()+-]{1,40}$")


def limpiar_modelo(valor):
    """Modelo apto para mostrar: sin el prefijo «Claude » y de 32 caracteres como máximo."""
    if not isinstance(valor, str) or not MODELO_VALIDO.match(valor.strip()):
        return ""
    valor = valor.strip()
    if valor.startswith("Claude ") and len(valor) > 7:
        valor = valor[7:]
    return valor[:32].strip()


def modelo_de(agente, motor):
    """Modelo que reportó la sesión del agente; "" si no hay o es de otro motor.
    Con un modelo local, el configurado: el pie de Claude Code no lo nombra bien."""
    local = config.modelos_locales().get(motor)
    if local:
        return local["modelo"][:32]
    if motor not in config.MOTORES:
        return ""
    u = config.uso(agente)
    if (u.get("motor") or "claude") != motor:
        return ""
    return limpiar_modelo(u.get("modelo"))

COLUMNAS, FILAS = 140, 45
VOZ_ACCIONES = ("despertar", "ajustes", "nuevo", "agente", "terminal", "marcar_todos", "marcar_seguros", "ejecutar", "si", "no")
TECLAS = {"Enter", "Escape", "Tab", "Up", "Down", "1", "2", "3"}


def token_persistente():
    """Token de las acciones. Se guarda (solo lectura del dueño) para que reiniciar
    el panel no invalide las páginas que ya están abiertas."""
    ruta = os.path.join(HOME_AG, "panel.token")
    try:
        valor = open(ruta, encoding="utf-8").read().strip()
        if len(valor) >= 24:
            return valor
    except OSError:
        pass
    valor = secrets.token_urlsafe(32)
    os.makedirs(HOME_AG, exist_ok=True)
    descriptor = os.open(ruta, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as fh:
        fh.write(valor)
    return valor


TOKEN = token_persistente()
PUERTO = 4310
CAT = {
    i: json.load(open(os.path.join(DIR, "locales", f"{i}.json"), encoding="utf-8"))
    for i in IDIOMAS
}
_cache = {}
_cache_lock = threading.Lock()


def sh(*args, cwd=None, espera=5, entrada=None):
    try:
        r = subprocess.run(args, capture_output=True, text=True, cwd=cwd, timeout=espera, input=entrada)
        return r.stdout.rstrip() if r.returncode == 0 else ""
    except Exception:
        return ""


def cacheado(clave, vida, fn):
    """Devuelve el valor en caché; si venció, lo recalcula en segundo plano."""
    ahora = time.time()
    with _cache_lock:
        ts, valor, ocupado = _cache.get(clave, (0, None, False))
        if ahora - ts < vida or ocupado:
            return valor
        _cache[clave] = (ts, valor, True)

    def trabajo():
        nuevo = fn()
        with _cache_lock:
            _cache[clave] = (time.time(), nuevo, False)

    threading.Thread(target=trabajo, daemon=True).start()
    return valor


def en_revision(repo, base):
    txt = (sh("git", "-C", repo, "show", f"origin/{base}:tasks/TASKS.md")
           or sh("git", "-C", repo, "show", f"{base}:tasks/TASKS.md"))
    return len(re.findall(r"^\s*- \[r\] ", txt, re.M))


def pull_request(wt, rama):
    crudo = sh("gh", "pr", "view", rama, "--json", "url,number,state", cwd=wt, espera=10)
    try:
        return json.loads(crudo)
    except Exception:
        return {}


def ventanas_vivas():
    return set(sh("tmux", "list-windows", "-t", sesion(), "-F", "#W").splitlines())


def proyectos_con_estado():
    return {os.path.basename(f)[:-5] for f in glob.glob(os.path.join(HOME_AG, "estado", "*.json"))}


APODO_MAX = 40


def _clave_apodo(texto):
    """Forma comparable de un nombre: sin mayúsculas, acentos ni signos («SR-22» → «sr22»)."""
    t = unicodedata.normalize("NFD", str(texto or "")).replace("ß", "ss")
    return "".join(c for c in t.lower() if c.isalnum() and not unicodedata.combining(c))


def apodos():
    """{agente: apodo} de los agentes que siguen teniendo estado (apodos.json en HOME_AG)."""
    try:
        with open(os.path.join(HOME_AG, "apodos.json"), encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError):
        return {}
    if not isinstance(d, dict):
        return {}
    vivos = proyectos_con_estado()
    return {k: v for k, v in d.items() if k in vivos and isinstance(v, str) and v}


def api_apodo(datos, idioma):
    """POST /api/apodo {agente, apodo}: pone, cambia o quita (vacío) el apodo, único entre agentes."""
    t = CAT[idioma]
    agente, apodo = datos.get("agente"), datos.get("apodo", "")
    con_estado = proyectos_con_estado()
    if not isinstance(agente, str) or not NOMBRE_OK.match(agente) or agente not in con_estado:
        return 404, {"mensaje": t["apodo_invalido"]}
    if not isinstance(apodo, str):
        return 400, {"mensaje": t["apodo_invalido"]}
    apodo = " ".join(apodo.split())
    actuales = apodos()
    if apodo:
        clave = _clave_apodo(apodo)
        if len(apodo) > APODO_MAX or not clave:
            return 400, {"mensaje": t["apodo_invalido"]}
        for otro in sorted(con_estado - {agente}):
            if clave in (_clave_apodo(otro), _clave_apodo(actuales.get(otro))):
                return 409, {"mensaje": t["apodo_repetido"].format(agente=otro)}
        actuales[agente] = apodo
    else:
        actuales.pop(agente, None)
    os.makedirs(HOME_AG, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=HOME_AG, prefix=".apodos.", suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(actuales, f, ensure_ascii=False, indent=2)
    os.replace(tmp, os.path.join(HOME_AG, "apodos.json"))
    return 200, {"apodo": apodo}


def abiertos_por_proyecto():
    """{proyecto: n} de agentes abiertos: con estado legible, en carpetas() y con ventana tmux viva."""
    vivas, validos, cuenta = ventanas_vivas(), set(carpetas()), Counter()
    for f in glob.glob(os.path.join(HOME_AG, "estado", "*.json")):
        agente = os.path.basename(f)[:-5]
        if agente not in vivas:
            continue
        try:
            with open(f, encoding="utf-8") as fh:
                proyecto = json.load(fh).get("proyecto")
        except (OSError, ValueError, AttributeError):
            continue
        if isinstance(proyecto, str) and proyecto in validos:
            cuenta[proyecto] += 1
    return cuenta


# ── Colores de la terminal: secuencias ANSI → HTML ─────────────────────────
PALETA = ["#6b7280", "#ff7b72", "#7ee787", "#e3b341", "#79c0ff", "#d2a8ff", "#76e3ea", "#d7dce4",
          "#8b949e", "#ffa198", "#a5f0b0", "#f2cc60", "#a5d6ff", "#e2c5ff", "#b3f0ff", "#ffffff"]
ESCAPE = re.compile(r"\x1b\[([0-9;?]*)([A-Za-z])|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()][A-Za-z0-9]")


def color256(n):
    if n < 16:
        return PALETA[n]
    if n < 232:
        n -= 16
        r, g, b = (n // 36, (n // 6) % 6, n % 6)
        return "#%02x%02x%02x" % tuple(0 if v == 0 else 55 + 40 * v for v in (r, g, b))
    gris = 8 + 10 * (n - 232)
    return "#%02x%02x%02x" % (gris, gris, gris)


URL = re.compile(r"https?://[^\s<>\"'`│┃]+")


def enlazar(trozo):
    """Escapa el texto y convierte las URLs http(s) en enlaces que abren en pestaña nueva."""
    out, pos = [], 0
    for m in URL.finditer(trozo):
        u = m.group(0).rstrip(".,;:!?)]}»…")
        out.append(html.escape(trozo[pos:m.start()], quote=False))
        out.append(f'<a href="{html.escape(u, quote=True)}" target="_blank" rel="noopener noreferrer">{html.escape(u, quote=False)}</a>')
        pos = m.start() + len(u)
    out.append(html.escape(trozo[pos:], quote=False))
    return "".join(out)


def ansi_html(txt):
    out, pos = [], 0
    fg, negrita, tenue = None, False, False

    def emitir(trozo):
        if not trozo:
            return
        estilo = []
        if fg:
            estilo.append(f"color:{fg}")
        if negrita:
            estilo.append("font-weight:600")
        if tenue:
            estilo.append("opacity:.6")
        seguro = enlazar(trozo)
        out.append(f'<span style="{";".join(estilo)}">{seguro}</span>' if estilo else seguro)

    for m in ESCAPE.finditer(txt):
        emitir(txt[pos:m.start()])
        pos = m.end()
        if m.group(2) != "m":
            continue
        try:
            cods = [int(c) if c else 0 for c in (m.group(1) or "0").split(";")]
        except ValueError:
            continue
        i = 0
        while i < len(cods):
            c = cods[i]
            if c == 0:
                fg, negrita, tenue = None, False, False
            elif c == 1:
                negrita = True
            elif c == 2:
                tenue = True
            elif c == 22:
                negrita = tenue = False
            elif 30 <= c <= 37:
                fg = PALETA[c - 30]
            elif 90 <= c <= 97:
                fg = PALETA[c - 90 + 8]
            elif c == 39:
                fg = None
            elif c in (38, 48):
                col = None
                if i + 2 < len(cods) and cods[i + 1] == 5:
                    col = color256(max(0, min(255, cods[i + 2])))
                    i += 2
                elif i + 4 < len(cods) and cods[i + 1] == 2:
                    col = "#%02x%02x%02x" % tuple(max(0, min(255, v)) for v in cods[i + 2:i + 5])
                    i += 4
                if c == 38:
                    fg = col
            i += 1
    emitir(txt[pos:])
    return "".join(out)


def pantalla(destino, filas=FILAS, historia=150):
    if sh("tmux", "display-message", "-p", "-t", destino, "#{window_width}x#{window_height}") != f"{COLUMNAS}x{filas}":
        sh("tmux", "resize-window", "-t", destino, "-x", str(COLUMNAS), "-y", str(filas))
    crudo = sh("tmux", "capture-pane", "-e", "-p", "-t", destino, "-S", f"-{historia}")
    lineas = [l.rstrip() for l in crudo.splitlines()]
    while lineas and not ESCAPE.sub("", lineas[-1]).strip():
        lineas.pop()
    return "\n".join(lineas)


RANGO = {"te_necesita": 0, "en_pausa": 1, "lanzando": 2, "trabajando": 3, "cerrado": 4}
NOMBRE_OK = re.compile(r"^[\w.@-]+$")   # agente: <proyecto> o <proyecto>@N


_pantallas = {}   # agente → (huella de su pantalla, cuándo cambió por última vez)


def estado_por_pantalla(agente):
    """Para motores sin hooks de estado (Codex): trabajando si su pantalla cambió
    hace poco, en pausa si lleva unos segundos quieta. Es una aproximación."""
    huella = hash(sh("tmux", "capture-pane", "-p", "-t", f"{sesion()}:{agente}"))
    anterior, cambio = _pantallas.get(agente, (None, time.time()))
    if huella != anterior:
        cambio = time.time()
    _pantallas[agente] = (huella, cambio)
    quieta = int(time.time() - cambio)
    return ("trabajando" if quieta < 10 else "en_pausa"), quieta


# Avisos de Claude Code antes de su primer hook (confiar en la carpeta, aceptar
# condiciones): sin esto el panel lo dejaría en «lanzando» mientras te espera.
CLAUDE_ARRANQUE = auto.CLAUDE_ARRANQUE


def espera_al_arrancar(agente, pantalla=None):
    if pantalla is None:
        pantalla = sh("tmux", "capture-pane", "-p", "-t", f"{sesion()}:{agente}")
    return any(s in pantalla for s in CLAUDE_ARRANQUE)


# Textos con los que Codex pide una respuesta de la persona.
CODEX_ESPERA = auto.CODEX_ESPERA


def estado_codex(agente, pantalla=None):
    """Estado de un agente Codex leyendo su pantalla: sus avisos de aprobación y el
    estado de su pie («Working» / «Ready»). También guarda el uso de la cuenta que
    muestra ese pie. Si no reconoce nada, recurre a si la pantalla cambia."""
    if pantalla is None:
        pantalla = sh("tmux", "capture-pane", "-p", "-t", f"{sesion()}:{agente}")
    cola = "\n".join(pantalla.splitlines()[-30:])
    _, quieta = estado_por_pantalla(agente)
    sesion_5h, semana = re.search(r"5h (\d+)% left", cola), re.search(r"weekly (\d+)%", cola)
    modelo = ""
    for linea in reversed(cola.splitlines()):
        if "· Ready ·" in linea or "· Working ·" in linea or re.search(r"5h \d+% left", linea):
            primero = linea.split(" · ", 1)[0].strip()
            if " · " in linea and "%" not in primero and primero not in ("Ready", "Working"):
                modelo = limpiar_modelo(primero)
            break
    if sesion_5h or semana or modelo:
        uso = {"actualizado": time.time(), "motor": "codex"}
        if sesion_5h:
            uso["sesion"] = 100 - int(sesion_5h.group(1))
        if semana:
            uso["semana"] = 100 - int(semana.group(1))
        if modelo:
            uso["modelo"] = modelo
        carpeta = os.path.join(HOME_AG, "uso")
        ruta = os.path.join(carpeta, f"{agente}.json")
        try:
            os.makedirs(carpeta, exist_ok=True)
            previo = config.uso(agente)
            if previo.get("motor") != "codex":
                previo = {}       # uso de otro motor: no se arrastra
            previo.update(uso)
            fd, tmp = tempfile.mkstemp(dir=carpeta, suffix=".tmp")
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as fh:
                    json.dump(previo, fh)
                os.replace(tmp, ruta)
            except BaseException:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                raise
        except OSError:
            pass
    if any(p in cola for p in CODEX_ESPERA):
        return "te_necesita", quieta
    if "esc to interrupt" in cola or "· Working ·" in cola:
        return "trabajando", quieta
    if "· Ready ·" in cola:
        return "en_pausa", quieta
    return estado_por_pantalla(agente)


def resumen():
    """Para la app de escritorio (número en la barra de menú): agentes vivos que te necesitan."""
    vivos = [a for a in ligero() if a.get("viva")]
    esperan = [{"agente": a["agente"], "apodo": a.get("apodo", "")} for a in vivos if a.get("estado") == "te_necesita"]
    return {"te_necesita": len(esperan), "total": len(vivos), "agentes": esperan}


def ligero():
    """Estado de todos los agentes sin tocar git: sirve para listas de decenas."""
    vivas = ventanas_vivas()
    ap = apodos()
    agentes = []
    for f in sorted(glob.glob(os.path.join(HOME_AG, "estado", "*.json"))):
        try:
            d = json.load(open(f, encoding="utf-8"))
        except Exception:
            continue
        ag = os.path.basename(f)[:-5]
        p = d.get("proyecto") or ag
        viva = ag in vivas
        estado = d.get("estado", "lanzando") if viva else "cerrado"
        edad = max(0, int(time.time() - d.get("actualizado", time.time())))
        motor = (d.get("config") or {}).get("motor") or "claude"
        base = config.motor_base(motor)
        if viva and base == "codex":
            estado, edad = estado_codex(ag)
        elif viva and base == "claude" and estado == "lanzando" and espera_al_arrancar(ag):
            estado = "te_necesita"
        elif viva and base != "claude":
            estado, edad = estado_por_pantalla(ag)
        agentes.append({
            "agente": ag,
            "apodo": ap.get(ag, ""),
            "proyecto": p,
            "viva": viva,
            "estado": estado if estado in RANGO else "lanzando",
            "titulo": d.get("titulo") or "",
            "tarea": d.get("tarea") or "",
            "rama": d.get("rama") or "",
            "worktree": d.get("worktree") or "",
            "motor": motor,
            "modelo": modelo_de(ag, motor),
            "edad": edad,
        })
    agentes.sort(key=lambda a: (RANGO[a["estado"]], -a["edad"], a["agente"]))
    return agentes


def hace(seg, t):
    if seg < 90:
        return t["hace_s"].format(n=seg)
    if seg < 5400:
        return t["hace_min"].format(n=seg // 60)
    return t["hace_h"].format(n=seg // 3600)


def lista(idioma):
    """Fragmento de la barra lateral: filtros por estado y un botón por agente."""
    t = CAT[idioma]
    e = html.escape
    agentes = ligero()
    if not agentes:
        return f'<p class="vacio">{e(t["vacio"])}</p>'
    cuenta = lambda *estados: sum(1 for a in agentes if a["estado"] in estados)
    out = ['<div class="chips">']
    for clave, filtro, clase, n in (
        ("todos", "", "todos", len(agentes)),
        ("resumen_te_necesitan", "te_necesita", "te_necesita", cuenta("te_necesita")),
        ("resumen_en_pausa", "en_pausa", "en_pausa", cuenta("en_pausa")),
        ("resumen_activos", "lanzando,trabajando", "trabajando", cuenta("lanzando", "trabajando")),
        ("resumen_cerrados", "cerrado", "cerrado", cuenta("cerrado")),
    ):
        out.append(f'<button type="button" class="chip e-{clase}" data-filtro="{filtro}" aria-pressed="false"><b>{n}</b> {e(t[clave])}</button>')
    out.append("</div><ul>")
    for a in agentes:
        motor = nombre_motor(t, a["motor"])
        motor_modelo = f'{motor} · {a["modelo"]}' if a["modelo"] else motor
        estado = f'{t["estado_" + a["estado"]]} · {hace(a["edad"], t)}'
        visible = a.get("apodo", "") or a["agente"]
        busca = f'{a["agente"]} {a.get("apodo", "")} {a["titulo"]} {a["tarea"]} {motor} {a["modelo"]}'.lower()
        completo = (f'{a.get("apodo", "")} ({a["agente"]})' if a.get("apodo", "") else a["agente"]) + f', {estado}, {motor_modelo}' \
            + (f' — {a["titulo"]}' if a["titulo"] else "")
        r = auto.resumen(a["agente"])
        insignia = (t["auto_insignia_en"].format(s=r["segundos"]) if r["estado"] == "pendiente"
                    else t["auto_insignia_usados"].format(n=r["usados"], max=r["max"])
                    if r["usados"] and r["estado"] != "off" else "")
        out.append(
            f'<li><button type="button" class="item e-{a["estado"]}" data-p="{e(a["agente"], quote=True)}" '
            f'data-estado="{a["estado"]}" data-rango="{RANGO[a["estado"]]}" data-edad="{a["edad"]}" '
            f'data-nombre="{e(visible.lower(), quote=True)}" data-apodo="{e(a.get("apodo", ""), quote=True)}" '
            f'data-busca="{e(busca, quote=True)}" title="{e(completo, quote=True)}">'
            f'<i aria-hidden="true"></i><span class="n">{e(visible)}</span>'
            f'<span class="s">{e(estado)}</span>'
            f'<span class="m">{e(motor_modelo)}</span>'
            + (f'<span class="a">{e(insignia)}</span>' if insignia else '') +
            f'<span class="t">{e(a["titulo"])}</span></button></li>'
        )
    out.append(f'</ul><p id="nada" class="vacio" hidden>{e(t["sin_resultados"])}</p>')
    return "\n".join(out)


def auto_html(t, agente):
    """Valor de la fila «Auto-continuar» de la ficha."""
    e = html.escape
    r = auto.resumen(agente)
    if r["estado"] == "pendiente":
        return (f'{e(t["auto_en"].format(s=r["segundos"]))} '
                f'<button type="button" class="b" data-auto-cancelar="{e(agente, quote=True)}">{e(t["auto_cancelar"])}</button>')
    texto = {"off": t["auto_off"], "tope": t["auto_tope"], "sin_marca": t["auto_sin_marca"],
             "limite": t["auto_no_limite"], "bloqueo": t["auto_no_bloqueo"]}.get(r["estado"])
    return e(texto or t["auto_usados"].format(n=r["usados"], max=r["max"]))


def autonomia_de_sesion(agente):
    """Autonomía con la que corre la sesión viva (no la configurada). Las sesiones
    lanzadas antes de guardar `autonomia_sesion` se leen del guion de Claude."""
    try:
        d = json.load(open(os.path.join(HOME_AG, "estado", f"{agente}.json"), encoding="utf-8"))
    except Exception:
        return None
    if d.get("autonomia_sesion") in config.AUTONOMIAS:
        return d["autonomia_sesion"]
    guiones = [g for g in (os.path.join(HOME_AG, "run", f"{agente}{s}.sh") for s in ("", ".reanudar")) if os.path.isfile(g)]
    if not guiones:
        return None
    try:
        texto = open(max(guiones, key=os.path.getmtime), encoding="utf-8").read()
    except OSError:
        return None
    m = re.search(r"--permission-mode (\w+)", texto)
    return {"manual": "supervisada", "acceptEdits": "equilibrada", "auto": "autonoma"}.get(m.group(1)) if m else None


def ficha(idioma, agente):
    """Fragmento con los datos del agente elegido (aquí sí se consulta git)."""
    t = CAT[idioma]
    e = html.escape
    a = next((x for x in ligero() if x["agente"] == agente), None)
    if a is None:
        return ""
    proyecto = a["proyecto"]
    try:
        conf = json.load(open(REGISTRO, encoding="utf-8")).get(proyecto, {})
    except Exception:
        conf = {}
    base = conf.get("base", "main")
    wt = a["worktree"]
    hay_wt = os.path.isdir(wt)
    commits = ""
    if hay_wt:
        commits = (sh("git", "-C", wt, "rev-list", "--count", f"origin/{base}..HEAD")
                   or sh("git", "-C", wt, "rev-list", "--count", f"{base}..HEAD"))
    sucios = len(sh("git", "-C", wt, "status", "--porcelain").splitlines()) if hay_wt else 0
    filas = [
        (t["tarea"], e(t["sin_tarea"]) if a["tarea"] == "libre" else f"<code>st:{e(a['tarea'])}</code>"),
        (t["rama"], f"<code>{e(a['rama'])}</code>"),
        (t["commits"], e(str(commits or 0))),
        (t["sin_commit"], e(str(sucios))),
        (t["ultima_senal"], e(hace(a["edad"], t))),
    ]
    if conf.get("repo"):
        rev = cacheado(("rev", proyecto), 60, lambda r=conf["repo"], b=base: en_revision(r, b))
        if rev is not None:
            tope = config.global_()["tope_revision"]
            if tope:
                aviso = ' class="alerta"' if rev > tope else ""
                filas.append((t["en_revision"], f"<span{aviso}>{e(t['en_revision_valor'].format(n=rev, max=tope))}</span>"))
            elif rev:
                filas.append((t["en_revision"], e(str(rev))))
    pr = (cacheado(("pr", a["rama"]), 90, lambda w=wt, r=a["rama"]: pull_request(w, r)) if hay_wt and a["rama"] else None) or {}
    url = pr.get("url", "")
    if url.startswith("https://"):
        filas.append((t["pr"], f'<a href="{e(url, quote=True)}" target="_blank" rel="noopener">#{e(str(pr.get("number", "")))} · {e(str(pr.get("state", "")).lower())}</a>'))
    else:
        filas.append((t["pr"], f'<span class="tenue">{e(t["pr_ninguno"])}</span>'))
    conf = config.de_agente(agente)
    filas.append((t["motor"], e(nombre_motor(t, conf["motor"]))))
    modelo = modelo_de(agente, conf["motor"])
    if modelo:
        filas.append((t["modelo"], e(modelo)))
    else:
        clave = "modelo_pendiente" if conf["motor"] in config.MOTORES else "modelo_no_disponible"
        filas.append((t["modelo"], f'<span class="tenue">{e(t[clave])}</span>'))
    sesion = autonomia_de_sesion(agente) if a["viva"] else None
    if sesion and sesion != conf["autonomia"]:
        filas.append((t["autonomia"], f'<span class="alerta">{e(t["autonomia_pendiente"].format(nueva=t["autonomia_" + conf["autonomia"]], sesion=t["autonomia_" + sesion]))}</span>'))
    else:
        filas.append((t["autonomia"], e(t["autonomia_" + conf["autonomia"]])))
    filas.append((t["auto_titulo"], auto_html(t, agente)))
    u = config.uso(agente) if conf["motor"] in config.MOTORES else {}
    partes = []
    for clave, tope in (("semana", conf["limites"]["semana"]), ("sesion", conf["limites"]["sesion"])):
        if isinstance(u.get(clave), (int, float)):
            if conf["motor"] != "claude":   # con Codex el uso se muestra, pero el límite no se puede hacer cumplir
                partes.append(f'{e(t["uso_" + clave])} {u[clave]:.0f}%')
                continue
            limite = t["uso_limite"].format(n=tope) if tope else t["uso_sin_limite"]
            partes.append(f'{e(t["uso_" + clave])} {u[clave]:.0f}% <span class="tenue">({e(limite)})</span>')
    if isinstance(u.get("contexto_libre"), (int, float)):
        partes.append(e(t["uso_contexto"].format(n=f'{u["contexto_libre"]:.0f}')))
    if partes and conf["motor"] != "claude":
        partes.append(f'<span class="tenue">{e(t["uso_sin_control"])}</span>')
    if partes:
        filas.append((t["uso"], " · ".join(partes)))
    elif config.motor_base(conf["motor"]) and conf["motor"] not in config.MOTORES:
        filas.append((t["uso"], f'<span class="tenue">{e(t["uso_local"])}</span>'))
    elif conf["motor"] != "claude":
        clave = "uso_pendiente" if conf["motor"] == "codex" else "uso_codex"
        filas.append((t["uso"], f'<span class="tenue">{e(t[clave])}</span>'))
    sub = conf["subagentes"]
    filas.append((t["subagentes"], e(t["subagentes_max"].format(n=sub["max"]) if sub["permitidos"] else t["subagentes_no"])))
    tope = config.limite_alcanzado(agente, idioma) if conf["motor"] == "claude" else ""
    nombre = (f'{e(a.get("apodo", ""))} <span class="id-agente">{e(a["agente"])}</span>' if a.get("apodo", "") else e(a["agente"]))
    aviso = f'<p class="tope" role="status">{e(t["tope_alcanzado"].format(motivo=tope))}</p>' if tope else ""
    return (
        f'<div class="ficha e-{a["estado"]}" data-viva="{1 if a["viva"] else 0}" data-wt="{e(wt if hay_wt else "", quote=True)}">'
        f'<header><h2>{nombre}</h2><span class="estado"><i aria-hidden="true"></i>{e(t["estado_" + a["estado"]])}</span>'
        f'<button type="button" class="b" data-apodo-editar aria-expanded="false">{e(t["apodo_boton"])}</button>'
        f'<button type="button" class="b" data-ajustes>{e(t["ajustes"])}</button></header>'
        f'<form class="apodo-form" hidden><label>{e(t["apodo_etiqueta"])} '
        f'<input name="apodo" maxlength="{APODO_MAX}" autocomplete="off" spellcheck="false" value="{e(a.get("apodo", ""), quote=True)}"></label>'
        f'<button type="submit" class="b">{e(t["apodo_guardar"])}</button>'
        f'<button type="button" class="b" data-apodo-cancelar>{e(t["apodo_cancelar"])}</button>'
        f'<p class="apodo-ayuda">{e(t["apodo_ayuda"])}</p><p class="apodo-error" role="alert" hidden></p></form>{aviso}'
        f'<p class="titulo">{e(a["titulo"])}</p>'
        "<dl>" + "".join(f"<div><dt>{e(k)}</dt><dd>{v}</dd></div>" for k, v in filas) + "</dl></div>"
    )


# La caja `❯` con la sugerencia atenuada. Con varias palabras, Claude Code pinta cada una en su
# propio bloque atenuado, separados por espacios; se aceptan uno o más bloques y se unen.
SUGERIDA = re.compile(r"^(?:\x1b\[[0-9;]*m)*❯\xa0((?:\x1b\[2m[^\x1b]*\x1b\[0m[ \xa0]*)+)$")


def sugerencia(crudo):
    """Texto que el agente propone en su caja de entrada (aparece atenuado)."""
    for linea in reversed(crudo.split("\n")[-14:]):
        if "❯" in linea:
            m = SUGERIDA.match(linea)
            texto = " ".join(ESCAPE.sub("", m.group(1)).split()) if m else ""
            return "" if texto.startswith("Try ") else texto[:500]
    return ""


def terminal(idioma, proyecto):
    """Devuelve (HTML de la consola, sugerencia del agente)."""
    if proyecto in proyectos_con_estado() and proyecto in ventanas_vivas():
        crudo = pantalla(f"{sesion()}:{proyecto}", historia=config.de_agente(proyecto)["historial"])
        return ansi_html(crudo), sugerencia(crudo)
    return f'<span style="opacity:.6">{html.escape(CAT[idioma]["pantalla_vacia"])}</span>', ""


# ── Terminal propia del agente y comandos que propone ──────────────────────
_enviados = {}              # agente → comandos propuestos que ya se mandaron a su terminal
_envio_lock = threading.Lock()
RUTA_ENVIADOS = os.path.join(HOME_AG, "enviados.json")


def _guardar_enviados():
    """Llamar con `_envio_lock` tomado. En disco para que un reinicio del panel no los vuelva a ofrecer."""
    try:
        os.makedirs(HOME_AG, exist_ok=True)
        tmp = RUTA_ENVIADOS + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump({ag: sorted(v) for ag, v in _enviados.items() if v}, fh, ensure_ascii=False)
        os.replace(tmp, RUTA_ENVIADOS)
    except OSError:
        pass


def cargar_enviados():
    try:
        with open(RUTA_ENVIADOS, encoding="utf-8") as fh:
            datos = json.load(fh)
    except (OSError, ValueError):
        return
    if isinstance(datos, dict):
        with _envio_lock:
            for ag, cmds in datos.items():
                if isinstance(ag, str) and isinstance(cmds, list):
                    _enviados.setdefault(ag, set()).update(c for c in cmds if isinstance(c, str))
_abrir_lock = threading.Lock()
SIN_PROPUESTOS = {"comandos": [], "truncado": False}


def _detectar(agente):
    """Lee la consola del agente (sin colores, con las líneas ajustadas por tmux unidas) y extrae sus propuestas."""
    wid = shell.ventana_agente(sesion(), agente)
    if not wid:
        res = SIN_PROPUESTOS
    else:
        crudo = sh("tmux", "capture-pane", "-p", "-J", "-t", wid, "-S", "-2000")
        ancho = sh("tmux", "display-message", "-p", "-t", wid, "#{window_width}")
        motor = config.de_agente(agente)["motor"]
        res = propuestos.extraer(crudo, int(ancho) if ancho.isdigit() else COLUMNAS, config.motor_base(motor) or motor)
    with _envio_lock:
        if agente in _enviados:
            antes = len(_enviados[agente])
            _enviados[agente] &= {c["texto"] for c in res["comandos"]}
            if len(_enviados[agente]) != antes:
                _guardar_enviados()
    return res


def propuestos_de(agente, fresco=False):
    clave = ("propuestos", agente)
    if fresco:
        valor = _detectar(agente)
        with _cache_lock:
            _cache[clave] = (time.time(), valor, False)
        return valor
    return cacheado(clave, 3, lambda: _detectar(agente)) or propuestos_de(agente, True)


def sin_enviar(agente):
    """Cuántos comandos propuestos se pueden ejecutar y aún no se han enviado (solo caché: no bloquea)."""
    datos = cacheado(("propuestos", agente), 3, lambda: _detectar(agente)) or SIN_PROPUESTOS
    ya = _enviados.get(agente, ())
    return sum(1 for c in datos["comandos"] if c["ejecutable"] and c["texto"] not in ya)


def shell_html(idioma, agente):
    """Devuelve (HTML de la terminal, abierta, libre)."""
    wid = shell.buscar(sesion(), agente)
    if not wid:
        return f'<span style="opacity:.6">{html.escape(CAT[idioma]["term_vacia"])}</span>', False, False
    return ansi_html(pantalla(wid, shell.FILAS, config.de_agente(agente)["historial"])), True, shell.libre(wid)


def propuestos_html(idioma, agente):
    """Lista de comandos propuestos. El texto exacto va en `data-cmd` y en `<code>`, escapado."""
    t, e = CAT[idioma], html.escape
    datos = propuestos_de(agente)
    ya = _enviados.get(agente, ())
    filas = []
    for c in datos["comandos"]:
        cmd, enviado = c["texto"], c["texto"] in ya
        riesgo = "".join(f'<span class="riesgo">{e(t["term_riesgo"])}: {e(t["riesgo_" + m])}</span> ' for m in c["riesgo"])
        aviso = f'<span class="tenue">{e(t["term_aviso_" + c["aviso"]])}</span> ' if c["aviso"] else ""
        estado = f'<span class="p-enviado">{e(t["term_enviado"])}</span> ' if enviado else ""
        copiar = f'<button type="button" class="b p-copiar">{e(t["term_copiar"])}</button>' if c["aviso"] == "completalo" else ""
        off = "" if c["ejecutable"] and not enviado else " disabled"
        filas.append(
            f'<li data-cmd="{e(cmd, quote=True)}" data-riesgo="{1 if c["riesgo"] else 0}" data-ejec="{1 if c["ejecutable"] else 0}">'
            f'<label><input type="checkbox" class="p-sel"{off}> <code>{e(cmd, quote=True)}</code></label>'
            f'<div class="p-meta">{riesgo}{aviso}{estado}{copiar}</div></li>')
    if not filas:
        return f'<p class="tenue">{e(t["term_ninguno"])}</p>'
    mas = f'<p class="tenue">{e(t["term_truncado"])}</p>' if datos["truncado"] else ""
    return f'<ul class="p-lista">{"".join(filas)}</ul>{mas}'


def accion_shell(datos):
    """POST {"shell": agente, "op": abrir|cerrar|tecla|texto|ejecutar}. Siempre por id de ventana."""
    i = datos.get("_idioma")
    agente, op = datos.get("shell"), datos.get("op")
    if not isinstance(agente, str) or not NOMBRE_OK.match(agente) or agente not in proyectos_con_estado():
        return 404, tr("p_agente_desconocido", i)
    ses = sesion()
    if op == "abrir":
        try:
            with _abrir_lock:
                shell.abrir(ses, agente)
        except shell.Rechazo as ex:
            return 409, tr(str(ex), i)
        return 200, "abierta"
    if op not in ("cerrar", "tecla", "texto", "ejecutar"):
        return 400, tr("p_peticion", i)
    tecla, texto = datos.get("tecla"), datos.get("texto")
    if op == "tecla" and not (isinstance(tecla, str) and tecla in shell.TECLAS):
        return 400, tr("p_tecla", i)
    if op in ("texto", "ejecutar") and not shell.texto_valido(texto):
        return 400, tr("p_peticion", i)
    if op == "ejecutar" and not any(
            texto in {c["texto"] for c in propuestos_de(agente, fresco)["comandos"] if c["ejecutable"]}
            for fresco in (False, True)):
        return 409, tr("p_term_ya_no", i)
    wid = shell.buscar(ses, agente)
    if op == "cerrar":
        if wid:
            shell.cerrar(wid)
        return 200, "cerrada"
    if not wid:
        return 409, tr("p_term_cerrada", i)
    with _envio_lock:
        if op == "tecla":
            enviado = shell.enviar_tecla(wid, tecla)
        else:
            if op == "ejecutar" and not shell.libre(wid):
                return 409, tr("p_term_ocupada", i)
            modo = config.de_agente(agente)["relevo"] if op == "ejecutar" else "nada"
            nuevo = op == "ejecutar" and texto not in _enviados.get(agente, ())
            if op == "ejecutar":
                # Se anota y se guarda en disco ANTES de enviar: el comando puede reiniciar este
                # mismo panel, y al volver hay que saber que se envió y deberle el relevo al agente.
                _enviados.setdefault(agente, set()).add(texto)
                _guardar_enviados()
                # Al terminar, el agente recibe qué se ejecutó y cómo salió (relevo.py).
                if modo != "nada":
                    relevo.registrar(agente, wid, texto, relevo.marca(wid), i, detalle=modo == "detalle")
            enviado = shell.enviar_texto(wid, texto)
            if not enviado and op == "ejecutar":
                if nuevo:
                    _enviados[agente].discard(texto)
                    _guardar_enviados()
                if modo != "nada":
                    relevo.retirar(agente, texto)
    return (200, "enviado") if enviado else (409, tr("p_term_cerrada", i))


TAREA_OK = re.compile(r"^[0-9a-f]{6,40}$")
COMANDO_OK = re.compile(r"^[\w.:-]{1,80}$")


def _descripcion(ruta):
    """`description:` del encabezado de un comando o skill, si lo tiene."""
    try:
        with open(ruta, encoding="utf-8", errors="replace") as fh:
            cabeza = fh.read(3000)
    except OSError:
        return ""
    m = re.search(r"^description:\s*[\"']?(.+?)[\"']?\s*$", cabeza, re.M) if cabeza.startswith("---") else None
    return m.group(1).strip()[:160] if m else ""


def _de_carpeta(base, origen):
    """Comandos (`commands/**/*.md`) y skills (`skills/<nombre>/SKILL.md`) de una carpeta .claude."""
    encontrados = []
    raiz = os.path.join(base, "commands")
    for carpeta, _, archivos in os.walk(raiz):
        for a in sorted(archivos):
            if a.endswith(".md"):
                rel = os.path.relpath(os.path.join(carpeta, a), raiz)[:-3].replace(os.sep, ":")
                if COMANDO_OK.match(rel):
                    encontrados.append({"c": "/" + rel, "d": _descripcion(os.path.join(carpeta, a)), "o": origen})
    raiz = os.path.join(base, "skills")
    try:
        nombres = sorted(os.listdir(raiz))
    except OSError:
        nombres = []
    for n in nombres:
        ficha_skill = os.path.join(raiz, n, "SKILL.md")
        if COMANDO_OK.match(n) and os.path.isfile(ficha_skill):
            encontrados.append({"c": "/" + n, "d": _descripcion(ficha_skill), "o": origen})
    return encontrados


def comandos(idioma, agente):
    """Comandos «/» que se pueden escribirle a un agente: los del proyecto (su
    carpeta .claude, donde también vive lo que instala un kit como dixi-spec-kit),
    los del usuario y los propios de su motor."""
    a = next((x for x in ligero() if x["agente"] == agente), None)
    if a is None:
        return []
    motor = config.motor_base(a["motor"]) or a["motor"]
    lista = []
    if motor == "claude":
        if os.path.isdir(a["worktree"]):
            lista += _de_carpeta(os.path.join(a["worktree"], ".claude"), "proyecto")
        lista += _de_carpeta(os.path.expanduser("~/.claude"), "usuario")
    try:
        propios = json.load(open(os.path.join(DIR, "comandos.json"), encoding="utf-8")).get(motor, [])
    except Exception:
        propios = []
    lista += [{"c": p["c"], "d": p.get(idioma) or p.get("en", ""), "o": "motor"} for p in propios]
    vistos, unicos = set(), []
    for c in lista:                      # gana el primero: proyecto, luego usuario, luego motor
        if c["c"] not in vistos:
            vistos.add(c["c"])
            unicos.append(c)
    return unicos


def carpeta():
    """Carpeta de proyectos en uso. Se consulta en cada petición: cambiarla en Configuración no pide reiniciar."""
    return config.carpeta_proyectos()


def carpetas():
    """Repos git que son hijos directos de la carpeta de proyectos."""
    base = carpeta()
    try:
        nombres = sorted(os.listdir(base), key=str.lower) if base else []
    except OSError:
        return []
    return [n for n in nombres
            if NOMBRE_OK.match(n) and "@" not in n and not n.startswith(".")
            and os.path.exists(os.path.join(base, n, ".git"))]


def datos_config():
    """Lo que responde GET /api/config: la configuración global y lo que la pestaña Tareas necesita."""
    try:
        with open(REGISTRO, encoding="utf-8") as fh:
            registro = json.load(fh)
    except (OSError, ValueError):
        registro = {}
    return {"config": config.global_(), "carpeta_proyectos": info_carpeta(), "tablero": config.tablero() or "",
            "cola": config.cola(), "proyectos_cola": sorted(registro, key=str.lower) if isinstance(registro, dict) else [],
            "reglas": config.leer_reglas_propias()}


def reglas_base(idioma):
    """Reglas base que recibe todo agente, en el idioma de la página (o en inglés), para mostrarlas."""
    nombre = "worker-prompt.md" if idioma == "es" else f"worker-prompt.{idioma}.md"
    if not os.path.exists(os.path.join(DIR, nombre)):
        nombre = "worker-prompt.en.md"
    try:
        with open(os.path.join(DIR, nombre), encoding="utf-8") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def info_carpeta():
    """La carpeta de proyectos tal como la ve Configuración › Proyectos."""
    efectiva, origen = config.carpeta_proyectos(), config.origen_carpeta()
    modo = ("ninguna" if not efectiva else "carpeta") if origen == "config" else "predeterminada"
    entorno = next((v for v in ("DIXI_TOWER_PROJECTS", "DIXI_PROYECTOS_DIR") if os.environ.get(v)), "predeterminada")
    disponible = bool(efectiva) and os.path.isdir(efectiva)
    return {"modo": modo, "valor": efectiva if modo == "carpeta" else "", "efectiva": efectiva,
            "origen": origen, "disponible": disponible, "elegir": modo == "predeterminada" and not disponible,
            "base": config.entorno("DIXI_TOWER_PROJECTS", "DIXI_PROYECTOS_DIR", os.path.expanduser("~/projects")),
            "base_origen": entorno}


def validar_ruta(ruta, i):
    """(ruta real, tipo, texto del error, valores): `carpeta.revisar` con el mensaje ya en el idioma."""
    real, tipo, clave, valores = revision.revisar(ruta, HOME_AG)
    return real, tipo, (tr(clave, i, **valores) if clave else None), valores


def opciones_proyecto(idioma):
    e, t = html.escape, CAT[idioma]
    nombres, abiertos = carpetas(), abiertos_por_proyecto()
    opcion = lambda n, texto: f'<option value="{e(n, quote=True)}">{e(texto)}</option>'
    cabeza = opcion("", t["elige_proyecto"])
    if not abiertos:
        return cabeza + "".join(opcion(n, n) for n in nombres)
    def etiqueta(n):
        cuantos = t["n_abiertos_uno" if abiertos[n] == 1 else "n_abiertos_varios"].replace("{n}", str(abiertos[n]))
        return t["n_opcion_abiertos"].replace("{nombre}", n).replace("{n}", cuantos)
    con = [n for n in nombres if abiertos[n]]
    otros = [n for n in nombres if not abiertos[n]]
    grupo = lambda rotulo, ops: f'<optgroup label="{e(rotulo, quote=True)}">{"".join(ops)}</optgroup>'
    return (cabeza + grupo(t["n_grupo_abiertos"], [opcion(n, etiqueta(n)) for n in con])
            + (grupo(t["n_grupo_otros"], [opcion(n, n) for n in otros]) if otros else ""))


def opciones_tarea(idioma, repo):
    """Tareas [ ] con id del backlog del proyecto, leídas de su copia local (sin red)."""
    e = html.escape
    out = [f'<option value="libre">{e(CAT[idioma]["tarea_libre"])}</option>']
    txt = ""
    for ref in ("origin/HEAD", "origin/main", "origin/master", "HEAD"):
        txt = sh("git", "-C", repo, "show", f"{ref}:tasks/TASKS.md")
        if txt:
            break
    filas = []
    for n, linea in enumerate(txt.splitlines()):
        m = re.match(r"^\s*- \[ \] (.*)$", linea)
        st = m and re.search(r"<!--\s*st:([0-9a-f]+)\s*-->", m.group(1))
        if not st or "bloquead" in linea.lower():
            continue
        tit = re.search(r"\*\*(.+?)\*\*", m.group(1))
        pri = re.search(r"_\(P(\d)\)_", m.group(1))
        filas.append((int(pri.group(1)) if pri else 9, n, st.group(1), tit.group(1) if tit else m.group(1)))
    for pri, _, ident, titulo in sorted(filas)[:80]:
        marca = f"P{pri} · " if pri < 9 else ""
        out.append(f'<option value="{ident}">{e(marca + titulo[:110])}</option>')
    return "".join(out)


def lanzar(datos):
    i = datos.get("_idioma")
    tarea, instr = datos.get("tarea") or "libre", datos.get("instruccion") or ""
    if datos.get("ruta") is not None:
        destino, tipo, error, _ = validar_ruta(datos["ruta"], i)
        if error:
            return 400, error
        if tipo == "sin_git" and datos.get("iniciar_git") is not True:
            return 400, tr("p_ruta_sin_git", i)
        p = re.sub(r"[^\w-]", "-", os.path.basename(destino)).strip("-") or "repo"
    else:
        p = datos.get("proyecto")
        if not isinstance(p, str) or p not in carpetas():
            return 400, tr("p_proyecto_invalido", i)
        destino = os.path.join(carpeta(), p)
    if not isinstance(tarea, str) or not (tarea == "libre" or TAREA_OK.match(tarea)):
        return 400, tr("p_tarea_invalida", i)
    if not isinstance(instr, str) or len(instr) > 8000:
        return 400, tr("p_instruccion_invalida", i)
    instr = "".join(ch for ch in instr if ch in "\n\t" or ord(ch) >= 32).strip()
    issue = datos.get("issue")
    if issue is not None:
        # El encargo es el issue de GitHub (más la instrucción de la persona, si la hay).
        cat = CAT[i if i in CAT else IDIOMAS[0]]
        if tarea != "libre":
            return 400, cat["issues_error"]
        codigo, texto = issues.encargo(destino, issue, cat["issue_encargo"])
        if codigo != 200:
            return codigo, cat.get(texto.get("clave")) or cat["issues_error"]
        instr = texto + ("\n\n" + instr if instr else "")
    if tarea == "libre" and not instr:
        return 400, tr("falta_instruccion", i)
    args = ["bash", os.path.join(DIR, "agentes.sh"), "lanzar", destino, tarea]
    if datos.get("ruta") is not None and tipo == "sin_git":
        args.append("--iniciar-git")
    if datos.get("motor") in config.motores_disponibles():
        args += ["--motor", datos["motor"]]
    if datos.get("autonomia") in config.AUTONOMIAS:
        args += ["--autonomia", datos["autonomia"]]
    if datos.get("forzar") is True:
        args.append("--forzar")
    if instr:
        ruta = os.path.join(HOME_AG, "run", f"{p}.{int(time.time() * 1000)}.instruccion.txt")
        os.makedirs(os.path.dirname(ruta), exist_ok=True)
        with open(ruta, "w", encoding="utf-8") as fh:
            fh.write(instr + "\n")
        args += ["--instruccion", ruta]
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=240, env=entorno_idioma(datos))
    except subprocess.TimeoutExpired:
        return 500, tr("p_lanzar_lento", i)
    if r.returncode != 0:
        lineas = [l for l in r.stderr.strip().splitlines() if l.strip()]
        return 409, (lineas[-1] if lineas else tr("p_lanzar_fallo", i))[:400]
    creado = next((l[7:].strip() for l in r.stdout.splitlines() if l.startswith("AGENTE=")), p)
    return 200, creado


ADJUNTO_MAX = 25 * 1024 * 1024
# Guardar desde la pestaña Archivos: el texto (1 MiB) más el escape de JSON.
ARCHIVOS_MAX = 4 * archivos.MAX_TEXTO
ACCION_MAX = 65536   # cuerpo de /api/accion: cabe la configuración con unas reglas largas


def _worktree_de(datos):
    """Worktree del agente de una petición de la API, o None."""
    agente = datos.get("agente")
    if not isinstance(agente, str) or not NOMBRE_OK.match(agente) or agente not in proyectos_con_estado():
        return None
    try:
        raiz = json.load(open(config.ruta_estado(agente), encoding="utf-8")).get("worktree") or ""
    except (OSError, ValueError):
        return None
    return raiz if raiz and os.path.isdir(raiz) else None


def _pr_todos(idioma):
    """«Todos los proyectos»: PR abiertos de cada repositorio con algún agente en el panel."""
    raices = {}
    for agente in proyectos_con_estado():
        if NOMBRE_OK.match(agente):
            raiz = _worktree_de({"agente": agente})
            if raiz:
                raices[agente] = raiz
    codigo, res = pr.lista_todos(raices)
    for r in res.get("repos", []):
        if "clave" in r:
            r["mensaje"] = CAT[idioma].get(r["clave"]) or CAT[idioma]["pr_error"]
    if "clave" in res:
        res["mensaje"] = CAT[idioma].get(res["clave"]) or CAT[idioma]["pr_error"]
    return codigo, res


def api_pr(datos, idioma):
    """Pestaña PR y CI: estado del pull request del agente, log de un check fallido o, con el botón
    «Integrar PR» de la persona, integrarlo."""
    error = CAT[idioma]["pr_error"]
    op = datos.get("op")
    if op == "todos":
        return _pr_todos(idioma)
    raiz = _worktree_de(datos)
    if not raiz:
        return 404, {"mensaje": error}
    if op == "estado":
        codigo, res = pr.estado(raiz, datos.get("numero"))
    elif op == "lista":
        codigo, res = pr.lista(raiz)
    elif op == "log":
        codigo, res = pr.log_fallo(raiz, datos.get("url"))
    elif op == "integrar":
        codigo, res = pr.integrar(raiz, datos.get("numero"))
    else:
        return 400, {"mensaje": error}
    if "clave" in res:
        res["mensaje"] = CAT[idioma].get(res["clave"]) or error
        if res.get("detalle"):
            res["mensaje"] += " " + res["detalle"]
    return codigo, res


def api_issues(datos, idioma):
    """«Nuevo agente»: issues abiertos del proyecto elegido (o de la ruta escrita), para usarlos de encargo."""
    error = CAT[idioma]["issues_error"]
    if datos.get("ruta") is not None:
        destino, _, fallo, _ = validar_ruta(datos["ruta"], idioma)
        if fallo:
            return 400, {"mensaje": fallo}
    else:
        p = datos.get("proyecto")
        if not isinstance(p, str) or p not in carpetas():
            return 400, {"mensaje": error}
        destino = os.path.join(carpeta(), p)
    codigo, res = issues.listar(destino)
    if "clave" in res:
        res["mensaje"] = CAT[idioma].get(res["clave"]) or error
    return codigo, res


def api_pruebas(datos, idioma):
    """Pestaña Pruebas: estado, correr (guarda el comando del proyecto) o detener las pruebas del agente."""
    error = CAT[idioma]["pb_error"]
    raiz = _worktree_de(datos)
    if not raiz:
        return 404, {"mensaje": error}
    agente, op = datos["agente"], datos.get("op")
    try:
        proyecto = json.load(open(config.ruta_estado(agente), encoding="utf-8")).get("proyecto") or agente
    except (OSError, ValueError):
        proyecto = agente
    if op == "estado":
        codigo, res = 200, pruebas.estado(agente)
        detectado = pruebas.detectar(raiz)
        res.update(detectado=detectado, comando=pruebas.comando_guardado(proyecto) or detectado)
    elif op == "correr":
        try:
            pruebas.guardar_comando(proyecto, datos.get("comando"))
        except ValueError:
            return 400, {"mensaje": CAT[idioma]["pb_comando_invalido"]}
        codigo, res = pruebas.correr(agente, raiz, datos.get("comando"))
    elif op == "detener":
        codigo, res = pruebas.detener(agente)
    else:
        return 400, {"mensaje": error}
    if "clave" in res:
        res["mensaje"] = CAT[idioma].get(res["clave"]) or error
    return codigo, res


INSTRUCCION_MAX = 8000


def api_tarea(datos, idioma):
    """Pestaña Tarea: la ficha de la tarea del agente, o su instrucción si es libre; solo lectura."""
    error = CAT[idioma]["ta_error"]
    raiz = _worktree_de(datos)
    if not raiz:
        return 404, {"mensaje": error}
    if datos.get("op") != "ficha":
        return 400, {"mensaje": error}
    agente = datos["agente"]
    try:
        estado = json.load(open(config.ruta_estado(agente), encoding="utf-8"))
    except (OSError, ValueError):
        return 404, {"mensaje": error}
    if (estado.get("tarea") or "libre") == "libre":
        try:
            with open(os.path.join(HOME_AG, "run", f"{agente}.prompt.txt"), encoding="utf-8", errors="replace") as f:
                instruccion = f.read(INSTRUCCION_MAX)
        except OSError:
            instruccion = ""
        return 200, {"libre": True, "titulo": estado.get("titulo") or "", "instruccion": instruccion}
    codigo, res = tarea.ficha(raiz, estado.get("tarea"))
    if "clave" in res:
        res["mensaje"] = CAT[idioma].get(res["clave"]) or error
    return codigo, res


def api_cambios(datos, idioma):
    """Pestaña Cambios: resumen (rama, base, commits y archivos) o diff de un archivo, solo lectura."""
    error = CAT[idioma]["cb_error"]
    agente, op = datos.get("agente"), datos.get("op")
    if not isinstance(agente, str) or not NOMBRE_OK.match(agente) or agente not in proyectos_con_estado():
        return 404, {"mensaje": error}
    try:
        raiz = json.load(open(config.ruta_estado(agente), encoding="utf-8")).get("worktree") or ""
    except (OSError, ValueError):
        raiz = ""
    if not raiz or not os.path.isdir(raiz):
        return 404, {"mensaje": error}
    if op == "resumen":
        codigo, res = cambios.resumen(raiz)
    elif op == "diff":
        codigo, res = cambios.diff(raiz, datos.get("ruta"))
    else:
        return 400, {"mensaje": error}
    if "clave" in res:
        res["mensaje"] = CAT[idioma].get(res["clave"]) or error
    return codigo, res


def guardar_adjunto(agente, nombre, datos):
    """Guarda una copia de un archivo soltado o pegado en el panel y devuelve su
    ruta. Una página web no conoce la ruta original de lo que se le suelta, así
    que el agente trabaja sobre esta copia, en la carpeta de datos."""
    limpio = re.sub(r"[^\w.\-]", "_", os.path.basename(nombre or ""))[:100].lstrip(".") or "archivo"
    carpeta = os.path.join(HOME_AG, "adjuntos", agente)
    os.makedirs(carpeta, exist_ok=True)
    base, n = time.strftime("%m%d-%H%M%S"), 1
    ruta = os.path.join(carpeta, f"{base}-{limpio}")
    while os.path.exists(ruta):
        n += 1
        ruta = os.path.join(carpeta, f"{base}-{n}-{limpio}")
    with open(ruta, "wb") as fh:
        fh.write(datos)
    return ruta


def explorar(ruta, i=None):
    """Lista una carpeta del usuario para elegir una ruta real. Solo dentro de su
    carpeta personal y sin archivos ocultos (donde suelen vivir llaves y secretos)."""
    casa = os.path.realpath(os.path.expanduser("~"))
    actual = os.path.realpath(ruta if isinstance(ruta, str) and ruta else (carpeta() or casa))
    if not os.path.isdir(actual):
        actual = casa
    if actual != casa and not actual.startswith(casa + os.sep):
        return 403, tr("p_fuera_de_casa", i)
    try:
        nombres = sorted(os.listdir(actual), key=str.lower)
    except OSError:
        return 403, tr("p_sin_lectura", i)
    carpetas, archivos = [], []
    for n in nombres:
        if not n.startswith("."):
            (carpetas if os.path.isdir(os.path.join(actual, n)) else archivos).append(n)
    return 200, json.dumps({"ruta": actual, "padre": os.path.dirname(actual) if actual != casa else None,
                            "carpetas": carpetas[:500], "archivos": archivos[:500]}, ensure_ascii=False)


def aplicar_historial():
    """Fija en la sesión el historial que guarda tmux. En tmux 3.8 se aplica al momento a
    todas sus ventanas; en versiones anteriores, a las que se abran después."""
    if subprocess.run(["tmux", "has-session", "-t", "=" + sesion()], capture_output=True).returncode == 0:
        sh("tmux", "set-option", "-t", f"={sesion()}:", "history-limit", str(config.historial_tmux()))


def entorno_idioma(datos):
    """Entorno para el lanzador, con el idioma de la página que pidió la acción."""
    return {**os.environ, "DIXI_TOWER_LANG": datos.get("_idioma") or IDIOMAS[0]}


def accion(datos):
    """Ejecuta una acción de la página. Devuelve (código HTTP, mensaje)."""
    i = datos.get("_idioma")
    if "shell" in datos:
        return accion_shell(datos)
    if datos.get("explorar") is True:
        return explorar(datos.get("ruta"), i)
    if datos.get("lanzar") is True:
        return lanzar(datos)
    if datos.get("tareas") is True:
        repo, tipo, error, _ = validar_ruta(datos.get("ruta"), i)
        if not error and tipo != "repo":
            error = tr("p_ruta_sin_git", i)
        return (400, error) if error else (200, opciones_tarea(i or IDIOMAS[0], repo))
    if datos.get("revisar_ruta") is True:
        repo, tipo, error, valores = validar_ruta(datos.get("ruta"), i)
        if error:
            return 400, error
        opciones = (opciones_tarea(i or IDIOMAS[0], repo) if tipo == "repo"
                    else f'<option value="libre">{html.escape(CAT[i or IDIOMAS[0]]["tarea_libre"])}</option>')
        return 200, json.dumps({"git": tipo == "repo", "archivos": valores.get("archivos", 0), "opciones": opciones})
    if datos.get("guardar_config") is True:
        nueva, ag = datos.get("config"), datos.get("agente")
        if not isinstance(nueva, dict):
            return 400, tr("p_config_invalida", i)
        if ag is None:
            reglas = datos.get("reglas")
            if reglas is not None and (not isinstance(reglas, str) or len(reglas) > config.MAX_REGLAS):
                return 400, tr("p_reglas_largas" if isinstance(reglas, str) else "p_config_invalida", i)
            try:
                config.guardar_global(nueva)
            except ValueError as ex:
                return 400, tr(ex.args[0] if ex.args and ex.args[0] in ("p_carpeta_invalida", "p_tablero_invalido") else "p_config_invalida", i)
            if reglas is not None:
                config.guardar_reglas_propias(reglas)
            aplicar_historial()
            return 200, "guardada"
        if not isinstance(ag, str) or not NOMBRE_OK.match(ag) or ag not in proyectos_con_estado():
            return 404, tr("p_agente_desconocido", i)
        config.guardar_agente(ag, {k: v for k, v in nueva.items() if k not in ("carpeta_proyectos", "tablero")})
        aplicar_historial()
        return 200, "guardada"
    orden = "reanudar" if datos.get("reanudar") is True else "eliminar" if datos.get("eliminar") is True else None
    if orden:
        ag = datos.get("proyecto")
        if not isinstance(ag, str) or not NOMBRE_OK.match(ag) or ag not in proyectos_con_estado():
            return 404, tr("p_agente_desconocido", i)
        try:
            r = subprocess.run(["bash", os.path.join(DIR, "agentes.sh"), orden, ag], capture_output=True, text=True, timeout=90,
                               env=entorno_idioma(datos))
        except subprocess.TimeoutExpired:
            return 500, tr("p_lento", i)
        if r.returncode != 0:
            lineas = [l for l in r.stderr.strip().splitlines() if l.strip()]
            return 409, (lineas[-1] if lineas else tr("p_fallo", i))[:400]
        return 200, orden
    if "auto_cancelar" in datos:
        ag = datos["auto_cancelar"]
        if not isinstance(ag, str) or not NOMBRE_OK.match(ag) or ag not in proyectos_con_estado():
            return 404, tr("p_agente_desconocido", i)
        auto.cancelar(ag)
        return 200, "cancelado"
    p = datos.get("proyecto")
    if not isinstance(p, str) or p not in proyectos_con_estado() or p not in ventanas_vivas():
        return 404, tr("p_sin_ventana", i)
    destino = f"{sesion()}:{p}"
    if datos.get("detener") is True:
        subprocess.run(["bash", os.path.join(DIR, "agentes.sh"), "detener", p], capture_output=True, timeout=15)
        return 200, "detenido"
    tecla = datos.get("tecla")
    if tecla is not None:
        if tecla not in TECLAS:
            return 400, tr("p_tecla", i)
        subprocess.run(["tmux", "send-keys", "-t", destino, tecla], capture_output=True, timeout=5)
        return 200, "tecla enviada"
    texto = datos.get("texto")
    if isinstance(texto, str) and texto.strip() and len(texto) <= 8000:
        # Pegado entre corchetes: los saltos de línea llegan como texto, no como envíos.
        auto.enviar_texto(destino, texto)
        try:
            auto.humano(p)
        except Exception:
            pass
        return 200, "texto enviado"
    return 400, tr("p_peticion", i)


# ── Celular: lo que la puerta móvil (puerta.py) puede pedir de un agente ────
def movil_consola(agente):
    """Texto de la consola sin secuencias de color, o None si el agente no tiene ventana viva."""
    if agente not in proyectos_con_estado() or agente not in ventanas_vivas():
        return None
    return ESCAPE.sub("", pantalla(f"{sesion()}:{agente}", historia=config.de_agente(agente)["historial"]))


def movil_ficha(agente):
    """Datos del agente para el celular (aquí sí se consulta git). Sin rutas del disco."""
    a = next((x for x in ligero() if x["agente"] == agente), None)
    if a is None:
        return None
    try:
        base = json.load(open(REGISTRO, encoding="utf-8")).get(a["proyecto"], {}).get("base", "main")
    except Exception:
        base = "main"
    wt = a["worktree"]
    commits, sucios = 0, 0
    if wt and os.path.isdir(wt):
        cuenta = (sh("git", "-C", wt, "rev-list", "--count", f"origin/{base}..HEAD")
                  or sh("git", "-C", wt, "rev-list", "--count", f"{base}..HEAD"))
        commits = int(cuenta) if cuenta.strip().isdigit() else 0
        sucios = len(sh("git", "-C", wt, "status", "--porcelain").splitlines())
    datos = {k: v for k, v in a.items() if k != "worktree"}
    datos.update(te_necesita=bool(a["viva"]) and a["estado"] == "te_necesita", base=base, commits=commits, sin_commit=sucios)
    return datos


def movil_pr(agente):
    """PR de la rama del agente y sus checks: solo lectura."""
    raiz = _worktree_de({"agente": agente})
    return pr.estado(raiz) if raiz else (200, {"pr": None})


def api_celular(datos, idioma):
    """Ajustes › Celular: ligar (código de un solo uso y su QR), celulares ligados, quitar uno y la
    dirección pública de la puerta móvil. Solo la usa el panel de escritorio, con su token de página."""
    t = CAT[idioma]
    op = datos.get("op")
    puerto = puerta.puerto_configurado()

    def estado(**extra):
        return 200, dict(dispositivos=celular.listar(HOME_AG), direccion=celular.direccion(HOME_AG), puerto=puerto, **extra)

    if op == "estado":
        return estado()
    if op == "ligar":
        codigo = celular.nuevo_codigo(HOME_AG)
        enlace = celular.enlace(HOME_AG, codigo, puerto)
        try:
            dibujo = qr.svg(enlace)
        except ValueError:          # una dirección tan larga que no cabe: quedan el enlace y el código en texto
            dibujo = ""
        return estado(codigo=codigo, enlace=enlace, svg=dibujo, minutos=celular.VIGENCIA_CODIGO // 60)
    if op == "quitar":
        if not isinstance(datos.get("id"), str) or not celular.revocar(HOME_AG, datos["id"]):
            return 404, {"mensaje": t["cel_error"]}
        return estado()
    if op == "direccion":
        try:
            celular.guardar_direccion(HOME_AG, datos.get("valor"))
        except celular.Error:
            return 400, {"mensaje": t["cel_direccion_invalida"]}
        return estado()
    return 400, {"mensaje": t["cel_error"]}


def servicios_movil():
    return {"ficha": movil_ficha, "consola": movil_consola, "accion": accion, "pr": movil_pr}


RELEVO_QUIETA = 90   # segundos de pantalla quieta para dar por terminado un turno sin `Stop`


def estado_para_relevo(agente):
    a = next((x for x in ligero() if x["agente"] == agente), None)
    viva, estado = bool(a and a["viva"]), a["estado"] if a else None
    if viva and estado == "trabajando" and _turno_cortado(agente):
        estado = "en_pausa"
    return viva, estado


def _turno_cortado(agente):
    """Un agente Claude que el hook da por «trabajando» pero cuyo turno terminó sin `Stop` (p. ej.
    «API Error: Connection lost»): pantalla quieta hace rato, sin «esc to interrupt» ni menús y con
    la caja de entrada vacía."""
    if config.motor_base((config.de_agente(agente) or {}).get("motor") or "claude") != "claude":
        return False
    _, quieta = estado_por_pantalla(agente)
    if quieta < RELEVO_QUIETA:
        return False
    wid = shell.ventana_agente(sesion(), agente)
    return bool(wid) and auto._pantalla_libre(auto._capturar(wid) or "", "claude") == ""


def _pantalla_ocupada(wid, agente):
    """Borrador en la caja, menú o caja de permiso: escribir ahí lo mezclaría o elegiría una opción."""
    pantalla = auto._capturar(wid) or ""
    motor = (config.de_agente(agente) or {}).get("motor") or "claude"
    motivo = auto._pantalla_libre(pantalla, motor)
    if motivo == "caja":
        # Sin caja de entrada reconocible (terminal propia) no hay borrador que proteger.
        return auto._caja(auto._cola(pantalla)) is not None
    return bool(motivo)


def escribir_relevo(agente, texto):
    # Por id de ventana: `sesion:nombre` en tmux se resuelve por prefijo y podría ir a otro agente.
    wid = shell.ventana_agente(sesion(), agente)
    if not wid or _pantalla_ocupada(wid, agente):
        return False        # el relevo sigue pendiente y se reintenta en la siguiente pasada
    ok = auto.enviar_texto(wid, texto)
    if ok:
        try:
            auto.humano(agente)
        except Exception:
            pass
    return ok


CSS = """
:root{--fondo:#f5f6f8;--panel:#fff;--texto:#1c2330;--tenue:#667085;--borde:#e2e5ea;
--azul:#1f5fc4;--ambar:#b25e00;--rojo:#c0271d;--gris:#7a8494;--codigo:#f0f2f5;--sobre-azul:#fff;--elegido:#e8f0fd}
@media (prefers-color-scheme:dark){:root{--fondo:#11141a;--panel:#1a1f28;--texto:#e7eaf0;
--tenue:#98a2b3;--borde:#2c333f;--azul:#6ea8ff;--ambar:#f0a94a;--rojo:#ff7b6e;--gris:#8b95a5;--codigo:#232a35;--sobre-azul:#0d1117;--elegido:#22304a}}
*{box-sizing:border-box}
[hidden]{display:none!important}
html,body{height:100%}
body{margin:0;background:var(--fondo);color:var(--texto);
font:14px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
.app{display:grid;grid-template-columns:var(--lado-ancho,330px) minmax(0,1fr) auto;height:100vh}
.app > aside{position:relative}
aside{display:flex;flex-direction:column;min-height:0;background:var(--panel);border-right:1px solid var(--borde)}
.marca{padding:10px 12px 6px}
h1{margin:0;font-size:16px;letter-spacing:-.01em;display:flex;align-items:center;gap:8px}
.marca p{margin:0;color:var(--tenue);font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;display:none}
.vh{position:absolute;width:1px;height:1px;margin:-1px;padding:0;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap;border:0}
.controles{display:grid;gap:6px;padding:0 12px 8px}
.cr{display:flex;flex-wrap:wrap;gap:6px;align-items:stretch}
.cr input,.cr .ord{min-height:28px}
.cr input[type=search]{flex:1 1 0;min-width:0}
.cr .ord{flex:0 0 auto;display:block;width:42%}
.cr .ord select{height:100%;width:100%;min-width:0}
.cr button.b{min-height:28px;white-space:nowrap}
.cr .primario{flex:1 1 auto;padding:5px 10px}
.cr-g{display:flex;gap:6px;flex:0 0 auto}
.cr #abrir-config{padding:5px 10px}
#densidad{min-width:28px;padding:5px 8px;line-height:1.2}
input[type=search],input[type=text],input[type=url],select,textarea{width:100%;padding:5px 8px;border:1px solid var(--borde);border-radius:6px;
background:var(--fondo);color:var(--texto);font:13px/1.4 inherit;font-family:inherit}
#lado{flex:1;min-height:0;overflow-y:auto;scrollbar-gutter:stable;padding:0 8px 12px;border-top:1px solid var(--borde)}
.chips{display:flex;flex-wrap:wrap;gap:4px;padding:6px 4px 6px}
.chip{flex:0 0 auto;white-space:nowrap;min-height:24px;font-size:12px;padding:2px 8px;border-radius:999px;border:1px solid var(--borde);background:transparent;color:var(--texto);cursor:pointer}
.chip b{color:var(--c,var(--texto));font-variant-numeric:tabular-nums}
.chip[aria-pressed=true]{background:var(--elegido);border-color:var(--azul)}
#escucha{display:inline-flex;align-items:center;justify-content:center}
#escucha[aria-pressed=true]{background:var(--elegido);border-color:var(--azul);color:var(--azul)}
#lado ul{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:minmax(0,1fr);gap:2px}
.item{--cs:color-mix(in srgb,var(--c) 70%,var(--texto));--tt:color-mix(in srgb,var(--tenue) 70%,var(--texto));
display:grid;grid-template-columns:max-content minmax(0,max-content) minmax(0,1fr) auto;
grid-template-areas:"n n n a" "s m t t";position:relative;
gap:1px 8px;align-items:center;width:100%;min-height:42px;text-align:left;padding:4px 10px 4px 28px;
border:0;border-left:3px solid transparent;border-radius:6px;background:transparent;color:var(--texto);cursor:pointer;font:inherit;line-height:1.3}
.item:hover{background:var(--fondo)}
.item:focus-visible{outline:2px solid var(--azul);outline-offset:-2px}
.item[aria-current=true]{background:var(--elegido);border-left-color:var(--azul)}
.item i{position:absolute;left:8px;top:9px;width:9px;height:9px;border-radius:50%;background:var(--c)}
.item::after{display:none}
.item .n{grid-area:n;min-width:0;font-weight:600;font-size:13px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.item .s{grid-area:s;font-size:12px;color:var(--cs);white-space:nowrap;font-variant-numeric:tabular-nums}
.item .m{grid-area:m;min-width:0;font-size:11px;color:var(--texto);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.item .t{grid-area:t;min-width:0;font-size:11px;color:var(--tt);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.item .a{grid-area:a;font-size:11px;color:var(--ambar);white-space:nowrap;font-variant-numeric:tabular-nums}
.item .t::before{content:"— "}
.item .t:empty{display:none}
.comodo .item{display:grid;grid-template-columns:14px minmax(0,1fr);grid-template-areas:"i n" "i s" "i m" "i t";padding:8px 10px;gap:1px 8px}
.comodo .item::after{display:none}
.comodo .item i{position:static;margin-top:6px;grid-area:i;align-self:start}
.comodo .item .n{grid-area:n}.comodo .item .s{grid-area:s}.comodo .item .m{grid-area:m}.comodo .item .t{grid-area:t}
.comodo .item .a{grid-area:auto;grid-column:2}
.comodo .item .n{font-size:inherit}
.comodo .item .t::before{content:none}
.e-lanzando,.e-trabajando{--c:var(--azul)}.e-en_pausa{--c:var(--ambar)}
.e-te_necesita{--c:var(--rojo)}.e-cerrado{--c:var(--gris)}
.e-trabajando i,.e-lanzando i{animation:pulso 1.6s ease-in-out infinite}
@keyframes pulso{50%{opacity:.25}}
@media (prefers-reduced-motion:reduce){i{animation:none!important}}
.pie{padding:5px 12px;border-top:1px solid var(--borde);color:var(--tenue);font-size:11.5px;display:flex;flex-wrap:wrap;gap:2px 10px;align-items:center}
.pie .at{display:none}
.comodo .pie .at{display:inline}
.pie a{color:var(--azul);text-decoration:none}
.pie .idioma{position:relative;margin-left:auto}
.pie .idioma summary{cursor:pointer;list-style:none;color:var(--azul);padding:0 4px}
.pie .idioma summary::-webkit-details-marker{display:none}
.pie .idioma ul{position:absolute;right:0;bottom:100%;margin:0 0 4px;padding:4px 0;list-style:none;background:var(--panel);border:1px solid var(--borde);border-radius:6px;min-width:130px;z-index:5}
.pie .idioma li a{display:block;padding:3px 12px}
.pie .idioma a[aria-current]{color:var(--texto);font-weight:600}
main{display:flex;flex-direction:column;min-width:0;min-height:0;padding:14px 18px 14px}
#fuera{display:none;margin:0 0 10px;padding:8px 12px;border:1px solid var(--rojo);border-radius:8px;color:var(--rojo)}
#fuera.visible{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;justify-content:space-between}
#fuera.suave{border-color:var(--borde);color:var(--tenue)}
#fuera .f-suave,#fuera.suave .f-duro{display:none}
#fuera.suave .f-suave{display:inline}
#vacio{margin:auto;color:var(--tenue)}
#detalle{display:flex;flex-direction:column;flex:1;min-height:0}
.ficha header{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}
h2{margin:0;font-size:17px}
.estado{display:inline-flex;align-items:center;gap:7px;color:var(--c);font-weight:600;font-size:13px}
.estado i{width:9px;height:9px;border-radius:50%;background:var(--c)}
.titulo{margin:4px 0 8px}
dl{margin:0;display:flex;flex-wrap:wrap;gap:6px 22px}
dt{color:var(--tenue);font-size:11.5px}
dd{margin:0;font-size:13px;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}
code{font:12px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--codigo);padding:1px 5px;border-radius:4px}
.ficha a{color:var(--azul);text-decoration:none}
.alerta{color:var(--rojo);font-weight:600}.tenue,.vacio{color:var(--tenue)}
.vacio{padding:12px 8px;font-size:13px}
.barra{display:flex;align-items:center;justify-content:space-between;gap:12px;margin:12px 0 6px}
h3{margin:0;font-size:11.5px;font-weight:600;color:var(--tenue);text-transform:uppercase;letter-spacing:.05em}
.letra{display:inline-flex;gap:6px;align-items:center;color:var(--tenue);font-size:12px}
#term{flex:1;min-height:120px;margin:0;padding:12px 14px;background:#0d1117;color:#d7dce4;border-radius:8px 8px 0 0;
overflow:auto;font:12px/1.4 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre;tab-size:8}
#consola{background:var(--codigo);border-radius:0 0 8px 8px;padding:10px;position:relative}
#sugerencias{position:absolute;left:10px;right:10px;bottom:calc(100% - 4px);margin:0;padding:4px;list-style:none;max-height:300px;overflow-y:auto;
background:var(--panel);border:1px solid var(--borde);border-radius:8px;box-shadow:0 8px 24px rgba(0,0,0,.28);z-index:5}
#sugerencias li{display:grid;grid-template-columns:minmax(120px,max-content) minmax(0,1fr) max-content;gap:12px;align-items:baseline;padding:6px 9px;border-radius:5px;cursor:pointer;font-size:13px}
#sugerencias li[aria-selected=true]{background:var(--elegido)}
#sugerencias b{font:600 12.5px ui-monospace,SFMono-Regular,Menlo,monospace}
#sugerencias span{color:var(--tenue);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
#sugerencias small{color:var(--tenue);font-size:11px}
#consola textarea{display:block;resize:vertical;min-height:48px;background:var(--panel)}
.botones{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;margin-top:8px}
.teclas{display:inline-flex;flex-wrap:wrap;gap:6px;align-items:center;font-size:12.5px}
button.b{font:13px/1 inherit;font-family:inherit;padding:7px 10px;border-radius:6px;border:1px solid var(--borde);
background:var(--panel);color:var(--texto);cursor:pointer}
button.b:hover{border-color:var(--tenue)}
button.primario{background:var(--azul);border-color:var(--azul);color:var(--sobre-azul);font-weight:600;padding:7px 18px}
button.peligro{margin-left:auto;color:var(--rojo)}
button.peligro.armado{background:var(--rojo);border-color:var(--rojo);color:var(--sobre-azul)}
#p-ejecutar.armado{background:var(--rojo);border-color:var(--rojo);color:var(--sobre-azul);font-weight:700}
:focus-visible{outline:2px solid var(--azul);outline-offset:1px}
#term:focus{box-shadow:0 0 0 2px var(--azul)}
#term a{color:inherit;text-decoration:underline;text-decoration-color:#79c0ff;text-underline-offset:2px}
#term a:hover{color:#79c0ff}
.ayuda{margin:8px 0 0;font-size:12px;color:var(--tenue)}
#consola [data-detener]{margin-left:0}
#caja-ayuda{margin-top:6px}
#caja-ayuda summary{width:max-content;font-size:11px;color:var(--tenue);cursor:pointer}
#caja-ayuda summary:hover{color:var(--texto)}
#caja-ayuda .ayuda{margin-top:4px}
.ayuda.discreta{margin-top:4px;font-size:11px;line-height:1.35;color:color-mix(in srgb,var(--tenue) 80%,var(--texto))}
#abrir-nuevo{padding:9px 12px}
#consola.soltar{outline:2px dashed var(--azul);outline-offset:-2px}
#ayuda-adjunto{color:var(--ambar)}
#ex-ruta{font:12.5px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--codigo);padding:6px 9px;border-radius:6px;overflow-wrap:anywhere;margin-top:12px}
#ex-lista{list-style:none;margin:10px 0 0;padding:0;max-height:46vh;overflow-y:auto;border:1px solid var(--borde);border-radius:8px}
#ex-lista button{display:block;width:100%;text-align:left;padding:7px 11px;border:0;border-bottom:1px solid var(--borde);background:transparent;color:var(--texto);font:13px/1.3 inherit;font-family:inherit;cursor:pointer}
#ex-lista li:last-child button{border-bottom:0}
#ex-lista button:hover{background:var(--elegido)}
#ex-lista .ex-carpeta{font-weight:600}
#ex-error{color:var(--rojo)}
#dictar{display:inline-flex;align-items:center;gap:6px}
.voz{margin:2px 10px 4px;font-size:12px}
#dictar.grabando{background:var(--rojo);border-color:var(--rojo);color:var(--sobre-azul)}
#ayuda-dictado{color:var(--rojo)}
input[type=number]{width:100%;padding:8px 10px;border:1px solid var(--borde);border-radius:6px;background:var(--fondo);color:var(--texto);font:13.5px/1.4 inherit;font-family:inherit}
.par{display:grid;grid-template-columns:1fr 1fr;gap:0 14px}
.ficha header .b{margin-left:auto;padding:5px 10px;font-size:12px}
.ficha header [data-apodo-editar]+[data-ajustes]{margin-left:0}
.id-agente{margin-left:6px;font-size:12px;font-weight:400;color:var(--gris)}
.apodo-form{display:flex;flex-wrap:wrap;gap:6px 8px;align-items:center;margin:8px 0;font-size:12.5px}
.apodo-form input{font:inherit;padding:4px 6px;min-width:12em}
.apodo-form .apodo-ayuda,.apodo-form .apodo-error{flex-basis:100%;margin:0;color:var(--gris)}
.apodo-form .apodo-error{color:var(--rojo)}
.tope{margin:8px 0 0;padding:8px 12px;border:1px solid var(--ambar);border-radius:8px;color:var(--ambar);font-size:13px}
#apagado{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;background:var(--codigo);border-radius:0 0 8px 8px;padding:12px;font-size:13px}
#r-error{color:var(--rojo);flex-basis:100%}
#aviso-carpeta{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;justify-content:space-between;margin:0 0 10px;padding:8px 12px;border:1px solid var(--ambar);border-radius:8px}
#aviso-carpeta[hidden]{display:none}
dialog{border:1px solid var(--borde);border-radius:12px;background:var(--panel);color:var(--texto);padding:20px 22px;width:min(580px,92vw)}
dialog::backdrop{background:rgba(0,0,0,.5)}
dialog p{margin:6px 0 0;font-size:13px}
dialog label{display:grid;gap:4px;margin-top:14px;font-size:12.5px;color:var(--tenue)}
dialog label.fila{display:flex;gap:8px;align-items:center;color:var(--texto)}
dialog textarea{resize:vertical}
.pestanas{display:flex;gap:4px;margin-top:14px;border-bottom:1px solid var(--borde)}
.pestanas button{font:13px/1 inherit;font-family:inherit;padding:8px 12px;border:0;border-bottom:2px solid transparent;background:transparent;color:var(--tenue);cursor:pointer}
.pestanas button[aria-selected=true]{color:var(--texto);font-weight:600;border-bottom-color:var(--azul)}
.ruta-fila{display:flex;gap:8px}.ruta-fila input{flex:1}
dialog fieldset{border:0;padding:0;margin:14px 0 0}dialog legend{padding:0;font-size:12.5px;color:var(--tenue)}
#n-error{color:var(--rojo)}
dialog .botones{justify-content:flex-end;margin-top:18px}
#ajustes{width:min(720px,94vw)}
dialog .pestanas{flex-direction:row;align-self:stretch;gap:4px}
#ajustes label{margin-top:10px;font-size:12px}
.aj-cabeza{display:flex;gap:12px;align-items:baseline;justify-content:space-between}
#aj-ver-detalle{flex:none;padding:0;border:0;background:none;color:var(--azul);font:12px/1.4 inherit;font-family:inherit;cursor:pointer;white-space:nowrap}
#aj-ver-detalle:hover{text-decoration:underline}
.aj-det{font-size:11.5px;line-height:1.4;margin-top:4px}
#ajustes:not(.detalle) .aj-det{display:none}
#cel-qr{width:220px;max-width:100%;margin:10px 0;background:#fff;border-radius:8px;overflow:hidden}#cel-qr svg{display:block;width:100%;height:auto}
#cel-enlace,#cel-codigo{word-break:break-all;user-select:all}
#cel-lista{list-style:none;margin:6px 0;padding:0}#cel-lista li{display:flex;justify-content:space-between;align-items:center;gap:8px;margin:6px 0}
#aj-reglas{min-height:220px;font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;resize:vertical}
#aj-reglas-base{margin-top:10px}
#aj-reglas-sec{margin-top:18px;padding-top:12px;border-top:1px solid var(--borde)}
#aj-reglas-sec h3{margin:0;font-size:13px}
#aj-reglas-base summary{cursor:pointer;font-size:12.5px;color:var(--tenue)}
#aj-reglas-base pre{max-height:300px;overflow:auto;margin:6px 0 0;padding:10px 12px;background:var(--codigo);border-radius:8px;font:12px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap}
button:disabled,select:disabled{opacity:.55;cursor:default}
.term-botones{display:inline-flex;gap:8px;margin-left:auto}
#lateral{display:flex;min-height:0;height:100vh}
#shell{position:relative;display:flex;flex-direction:column;width:var(--sh-ancho,480px);min-width:320px;height:100vh;max-height:none;overflow:auto;padding:12px 14px;border-right:0;border-left:1px solid var(--borde);background:var(--panel);animation:sh-entra .16s ease-out}
@keyframes sh-entra{from{transform:translateX(24px);opacity:.4}}
#sh-sep{position:absolute;left:-4px;top:0;bottom:0;width:8px;cursor:col-resize;z-index:2;touch-action:none}
#sh-sep:hover,.arrastrando #sh-sep{background:var(--azul);opacity:.5}
#sh-sep:focus-visible{background:var(--azul);opacity:1;outline:2px solid var(--azul)}
#lado-sep{position:absolute;right:-4px;top:0;bottom:0;width:8px;cursor:col-resize;z-index:3;touch-action:none}
#lado-sep:hover,.arrastrando #lado-sep{background:var(--azul);opacity:.5}
#lado-sep:focus-visible{background:var(--azul);opacity:1;outline:2px solid var(--azul)}
.arrastrando{user-select:none;cursor:col-resize}
.sh-pestana{writing-mode:vertical-rl;align-self:center;padding:12px 6px;border:1px solid var(--borde);border-right:0;border-radius:8px 0 0 8px;background:var(--panel);color:var(--texto);font-size:13px;line-height:1;font-family:inherit;cursor:pointer}
.sh-pestana.en-cola{border-color:var(--azul)}
.sh-pestana:hover{border-color:var(--tenue)}
#sh-pestana-n{display:inline-block;min-width:18px;padding:3px 0;border-radius:999px;background:var(--azul);color:var(--sobre-azul);font-size:11px;font-weight:600;text-align:center;writing-mode:horizontal-tb}
@media (prefers-reduced-motion:reduce){#shell{animation:none}}
.sh-cab{display:flex;flex-wrap:wrap;gap:6px 14px;align-items:center}
.sh-cab .b{margin-left:auto;padding:5px 10px;font-size:12px}
.sh-cab .letra{margin-left:auto}
.sh-cab .letra .b{margin-left:0;padding:5px 8px}
.aviso-term{margin:8px 0;padding:8px 10px;border:1px solid var(--ambar);border-radius:6px;color:var(--ambar);font-size:12.5px}
.p-lista{list-style:none;margin:6px 0;padding:0;display:grid;gap:4px}
.p-lista li{padding:5px 8px;border:1px solid var(--borde);border-radius:6px}
.p-lista label{display:flex;gap:8px;align-items:baseline;margin:0;color:var(--texto);font-size:13px}
.p-lista code{white-space:pre-wrap;overflow-wrap:anywhere}
.p-meta{display:flex;flex-wrap:wrap;gap:4px 10px;align-items:center;margin-left:24px;font-size:12px}
.p-meta:empty{display:none}
.riesgo{color:var(--rojo);font-weight:600}
.p-enviado{color:var(--tenue);font-style:italic}
#sh-term{flex:1 1 240px;min-height:160px;margin:8px 0 0;padding:10px 12px;background:#0d1117;color:#d7dce4;border-radius:8px 8px 0 0;overflow:auto;font:12px/1.4 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre}
#sh-cerrada{display:flex;gap:12px;align-items:center;margin-top:8px}
#sh-form{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;padding:8px;background:var(--codigo);border-radius:0 0 8px 8px}
#sh-input{flex:1 1 260px;width:auto;font-family:ui-monospace,SFMono-Regular,Menlo,monospace}
#sh-error{color:var(--rojo)}
.pestanas{display:flex;flex-direction:column;gap:8px;align-self:center}
#archivos{position:relative;display:flex;flex-direction:column;width:min(380px,40vw);min-width:260px;height:100vh;overflow:auto;padding:12px 14px;border-left:1px solid var(--borde);background:var(--panel);animation:sh-entra .16s ease-out}
#ar-raiz{overflow-wrap:anywhere;font-size:12px}
#cambios{position:relative;display:flex;flex-direction:column;width:min(460px,45vw);min-width:280px;height:100vh;overflow:auto;padding:12px 14px;border-left:1px solid var(--borde);background:var(--panel);animation:sh-entra .16s ease-out}
#cb-info{overflow-wrap:anywhere;font-size:12px}
#pr{position:relative;display:flex;flex-direction:column;width:min(440px,44vw);min-width:280px;height:100vh;overflow:auto;padding:12px 14px;border-left:1px solid var(--borde);background:var(--panel);animation:sh-entra .16s ease-out}
#pruebas{position:relative;display:flex;flex-direction:column;width:min(480px,46vw);min-width:280px;height:100vh;overflow:auto;padding:12px 14px;border-left:1px solid var(--borde);background:var(--panel);animation:sh-entra .16s ease-out}
#tarea{position:relative;display:flex;flex-direction:column;width:min(460px,45vw);min-width:280px;height:100vh;overflow:auto;padding:12px 14px;border-left:1px solid var(--borde);background:var(--panel);animation:sh-entra .16s ease-out}
.ta-nombre{margin:6px 0 0;font-weight:600;overflow-wrap:anywhere}
.ta-etiquetas{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:6px 0 0;font-size:11.5px}
.ta-m-x{color:#3fb950;border-color:#3fb950}.ta-m-r{color:#a371f7;border-color:#a371f7}.ta-m-\\~{color:#d29922;border-color:#d29922}
.ta-ruta{margin:4px 0 0;font-size:12px;overflow-wrap:anywhere}
#tarea h4{margin:14px 0 4px;font-size:12px;color:var(--tenue);text-transform:uppercase;letter-spacing:.04em}
.ta-historia{margin:0;font-size:12.5px;white-space:pre-line}
.ta-progreso{font-weight:400;text-transform:none;letter-spacing:0}
#ta-criterios ul{list-style:none;margin:0;padding:0;font-size:12.5px}
#ta-criterios li{display:flex;gap:8px;align-items:flex-start;padding:4px 0;border-bottom:1px solid var(--borde)}
#ta-criterios li input{margin:2px 0 0;flex:none}
#ta-criterios li.ta-hecho span{color:var(--tenue)}
#ta-criterios ol{margin:0;padding-left:20px;font-size:12.5px;list-style:decimal}
#ta-criterios ol li{display:list-item;border:0;padding:2px 0}
.ta-md{margin:8px 0 0;padding:10px 12px;background:#0d1117;color:#d7dce4;border-radius:8px;overflow:auto;font:12px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap}
#ta-extra details{margin-top:12px;font-size:12.5px}
.ta-botones{margin-top:12px}
.pb-cmd{display:grid;gap:4px;margin-top:8px;font-size:12px;color:var(--tenue)}
#pb-comando{font-family:ui-monospace,SFMono-Regular,Menlo,monospace}
.pb-botones{margin-top:8px}
.pb-est{margin:8px 0 0;font-size:12.5px;font-weight:600}
.pb-ok{color:#3fb950}.pb-fallo{color:#f85149}.pb-corriendo{color:#d29922}.pb-detenida,.pb-interrumpida,.pb-nada{color:var(--tenue)}
#pb-salida{flex:1 0 auto;min-height:120px;margin:8px 0 0;padding:10px 12px;background:#0d1117;color:#d7dce4;border-radius:8px;overflow:auto;font:12px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap}
.pr-enlace{display:block;margin-top:6px;font-weight:600;color:var(--texto);overflow-wrap:anywhere}
.pr-etiquetas{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:6px 0 0;font-size:11.5px}
.pr-et{padding:1px 7px;border:1px solid var(--borde);border-radius:9px}
.pr-OPEN{color:#3fb950;border-color:#3fb950}.pr-MERGED{color:#a371f7;border-color:#a371f7}.pr-CLOSED{color:#f85149;border-color:#f85149}
.pr-rev-APPROVED{color:#3fb950}.pr-rev-CHANGES_REQUESTED,.pr-conf{color:#f85149}
#pr-lista ul{list-style:none;margin:0;padding:0}
.pr-vista{display:flex;gap:6px;margin:6px 0 0}
.pr-vista .b[aria-pressed=true]{background:var(--elegido);border-color:var(--azul);color:var(--azul)}
.pr-repo{margin:10px 0 2px;font-size:12px;font-weight:600}
.pr-item{display:flex;gap:6px;align-items:baseline;width:100%;padding:4px 6px;border:0;border-bottom:1px solid var(--borde);background:none;color:var(--texto);font:inherit;font-size:12.5px;text-align:left;cursor:pointer}
.pr-item:hover,.pr-item[aria-current="true"]{background:var(--borde)}
.pr-item .pr-it-tit{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.pr-item .pr-et{font-size:11px}
#pr h4{margin:14px 0 4px;font-size:12px;color:var(--tenue);text-transform:uppercase;letter-spacing:.04em}
#pr-checks ul{list-style:none;margin:0;padding:0;font-size:12.5px}
#pr-checks li{display:flex;gap:8px;align-items:center;padding:3px 0;border-bottom:1px solid var(--borde)}
.pr-ch-nombre{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--texto);text-decoration:none}
a.pr-ch-nombre:hover{text-decoration:underline}
.pr-ch-ico{width:1.1em;text-align:center;font-weight:700}
.ch-ok{color:#3fb950}.ch-fallo{color:#f85149}.ch-curso{color:#d29922}.ch-cancelado,.ch-omitido,.ch-neutro{color:var(--tenue)}
.pr-pasar{font-size:11.5px;padding:2px 8px}
.pr-acciones{display:flex;gap:6px;align-items:center;margin:8px 0 0}
.pr-acciones button.peligro{margin-left:0}
.pr-com{margin:6px 0 0;padding:6px 8px;background:var(--codigo);border-radius:6px;font-size:12px}
.pr-com b{margin-right:6px}.pr-com .pr-txt{display:block;margin-top:3px;white-space:pre-wrap;overflow-wrap:anywhere}
#cb-commits p{margin:6px 0 0;font-size:12px}
#cb-commits ul{list-style:none;margin:4px 0 0;padding:0;font-size:12px}
#cb-commits li{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
#cb-commits code{color:var(--tenue);margin-right:4px}
#cb-lista{list-style:none;margin:6px 0 0;padding:0;font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace}
.cb-arch{display:flex;gap:8px;align-items:baseline;width:100%;padding:2px 6px;border:0;border-radius:4px;background:transparent;color:var(--texto);font:inherit;text-align:left;cursor:pointer}
.cb-arch:hover,.cb-arch[aria-current=true]{background:var(--codigo)}
.cb-arch:focus-visible{outline:2px solid var(--azul)}
.cb-nombre{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.cb-est{width:1.2em;font-weight:700}.cb-A{color:#3fb950}.cb-M{color:#d29922}.cb-D{color:#f85149}.cb-T{color:#d29922}
.cb-pend{font-size:10.5px;color:var(--tenue);border:1px solid var(--borde);border-radius:8px;padding:0 5px;white-space:nowrap}
.cb-cuenta{font-size:11.5px;white-space:nowrap}
.cb-cuenta .cb-mas{color:#3fb950}.cb-cuenta .cb-menos{color:#f85149}
#cb-diff{flex:1 0 auto;margin:8px 0 0;padding:10px 12px;background:#0d1117;color:#d7dce4;border-radius:8px;overflow:auto;font:12px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre}
#cb-diff .cb-mas{color:#3fb950;background:rgba(46,160,67,.12)}#cb-diff .cb-menos{color:#f85149;background:rgba(248,81,73,.12)}#cb-diff .cb-hunk{color:#79c0ff}#cb-diff .cb-meta{color:#8b949e}
#ar-arbol,#ar-arbol ul{list-style:none;margin:0;padding:0}
#ar-arbol{margin-top:6px;font:12.5px/1.55 ui-monospace,SFMono-Regular,Menlo,monospace}
#ar-arbol ul{padding-left:14px}
#ar-arbol [role=treeitem]{outline:none}
#ar-arbol [role=treeitem]>span{display:block;padding:1px 6px;border-radius:4px;cursor:pointer;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
#ar-arbol [role=treeitem]>span:hover,#ar-arbol [aria-selected=true]>span{background:var(--codigo)}
#ar-arbol [role=treeitem]:focus-visible>span{outline:2px solid var(--azul)}
#ar-arbol .oculto>span{opacity:.65}
#ar-arbol [role=treeitem]>span::before{content:"  ";white-space:pre;color:var(--tenue)}
#ar-arbol [aria-expanded=false]>span::before{content:"▸ "}
#ar-arbol [aria-expanded=true]>span::before{content:"▾ "}
#visor{width:min(1100px,94vw);height:88vh;padding:14px 16px}
#visor[open]{display:flex;flex-direction:column}
.vi-cab{display:flex;flex-wrap:wrap;gap:6px 12px;align-items:center}
.vi-cab h2{margin:0;font:600 13.5px ui-monospace,SFMono-Regular,Menlo,monospace;overflow-wrap:anywhere}
.vi-bot{display:flex;gap:8px;margin-left:auto}
#vi-error{color:var(--rojo)}
#vi-cuerpo{flex:1;min-height:0;margin-top:10px;display:flex;flex-direction:column}
#vi-cuerpo img{max-width:100%;max-height:100%;object-fit:contain;align-self:center}
#vi-cuerpo iframe{flex:1;width:100%;border:0;border-radius:8px;background:#fff}
.ed{position:relative;flex:1;min-height:0;border-radius:8px;background:#0d1117;overflow:hidden}
.ed pre,.ed textarea{position:absolute;inset:0;width:100%;height:100%;margin:0;padding:10px 12px;border:0;box-sizing:border-box;font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre;tab-size:4;overflow:auto}
.ed pre{color:#d7dce4;pointer-events:none;overflow:hidden}
.ed textarea{color:transparent;background:transparent;caret-color:#fff;resize:none;outline:none}
.ed textarea::selection{background:rgba(56,139,253,.45)}
.ed textarea:focus-visible{box-shadow:inset 0 0 0 2px var(--azul)}
.ed .k{color:#ff7b72}.ed .s{color:#a5d6ff}.ed .c{color:#8b949e;font-style:italic}.ed .n{color:#79c0ff}
@media (max-width:820px){#lado-sep{display:none}.app{grid-template-columns:1fr;height:auto}aside{max-height:45vh}main{height:100vh}
#lateral{height:auto}
#shell{position:fixed;inset:0 0 0 auto;width:calc(100vw - 16px)!important;min-width:0;max-width:none;max-height:none;height:auto;z-index:20;box-shadow:-8px 0 24px rgba(0,0,0,.35)}
#sh-sep{display:none}
.sh-pestana{position:fixed;right:0;bottom:16px;z-index:10}
.ar-pestana{bottom:132px}
.cb-pestana{bottom:248px}
.pr-pestana{bottom:364px}
.pb-pestana{bottom:480px}
.ta-pestana{bottom:596px}
#archivos,#cambios,#pr,#pruebas,#tarea{position:fixed;inset:0 0 0 auto;width:calc(100vw - 16px);min-width:0;height:auto;z-index:20;box-shadow:-8px 0 24px rgba(0,0,0,.35)}}
"""

JS = """
(function(){
  function $(id){return document.getElementById(id);}
  var lang=document.documentElement.lang,token=document.querySelector('meta[name="panel-token"]').content,
      lado=$('lado'),ficha=$('ficha'),term=$('term'),form=$('consola'),txt=form.querySelector('textarea'),
      filtro=$('filtro'),orden=$('orden'),fuera=$('fuera'),reloj=$('reloj'),detalle=$('detalle'),vacio=$('vacio'),
      parar=form.querySelector('[data-detener]');
  var sel=null,borradores={},filtroEstado='',armado=false,temporizador=null,propuesta='',ultimo=null,pulsando=false,enfocar=false,
      ladoAncho=+localStorage.getItem('torre.lado.ancho')||330,ladoAct=ladoAncho;
  orden.value=localStorage.getItem('torre.orden')||'atencion';
  var densidad=$('densidad'),panelAgentes=document.querySelector('.app > aside');
  function densidadPuesta(comodo){
    panelAgentes.classList.toggle('comodo',comodo);
    densidad.setAttribute('aria-pressed',comodo?'true':'false');
    densidad.title=densidad.dataset.titulo+': '+(comodo?densidad.dataset.comoda:densidad.dataset.compacta);
    densidad.setAttribute('aria-label',densidad.title);
  }
  densidadPuesta(localStorage.getItem('torre.densidad')==='comodo');
  densidad.addEventListener('click',function(){
    var si=densidad.getAttribute('aria-pressed')!=='true';
    localStorage.setItem('torre.densidad',si?'comodo':'compacto');densidadPuesta(si);});
  if(!orden.value)orden.value='atencion';

  function hora(){reloj.textContent=new Intl.DateTimeFormat(lang,{timeStyle:'medium'}).format(new Date());}
  // Un fallo suelto no avisa: el panel puede estar reiniciándose o la máquina, cargada. Si los fallos
  // siguen 3 s se muestra «reconectando» en gris; a los 15 s, el aviso rojo con la instrucción.
  var caidaDesde=0,caidaT=null,CAIDA_SUAVE=3000,CAIDA_DURA=15000;
  function avisar(){
    var ms=Date.now()-caidaDesde,duro=ms>=CAIDA_DURA;
    if(!caidaDesde||ms<CAIDA_SUAVE)return;
    fuera.classList.toggle('suave',!duro);fuera.setAttribute('role',duro?'alert':'status');fuera.classList.add('visible');
  }
  function vivo(){if(!caidaDesde)return;caidaDesde=0;clearInterval(caidaT);caidaT=null;fuera.classList.remove('visible');}
  function bien(){vivo();hora();}
  function mal(){if(!caidaDesde){caidaDesde=Date.now();caidaT=setInterval(avisar,1000);}avisar();}
  function traer(ruta){return fetch(ruta,{cache:'no-store'}).then(function(r){if(!r.ok)throw 0;vivo();return r.text();});}
  function tamLetra(el,clave){
    var n=parseInt(localStorage.getItem(clave)||'12',10)||12;
    return function(d){n=Math.max(8,Math.min(18,n+d));el.style.fontSize=n+'px';localStorage.setItem(clave,n);};
  }
  var letra=tamLetra(term,'torre.letra');
  function aplicarLado(px,guardar){
    var max=Math.max(240,innerWidth-420-320),s=$('lado-sep');
    ladoAct=Math.round(Math.min(max,Math.max(240,px)));
    document.querySelector('.app').style.setProperty('--lado-ancho',ladoAct+'px');
    s.setAttribute('aria-valuenow',ladoAct);s.setAttribute('aria-valuemax',max);
    s.setAttribute('aria-valuetext',s.dataset.texto.replace('{n}',ladoAct));
    if(guardar){ladoAncho=ladoAct;localStorage.setItem('torre.lado.ancho',ladoAncho);}
    aplicarAncho(ancho);
  }
  // La ayuda de la caja (atajos y adjuntos) va plegada; se recuerda si la abriste.
  var cajaAyuda=$('caja-ayuda');
  cajaAyuda.open=localStorage.getItem('torre.caja.ayuda')==='1';
  $('caja-ayuda').addEventListener('toggle',function(){localStorage.setItem('torre.caja.ayuda',cajaAyuda.open?'1':'0');});
  function items(){return [].slice.call(lado.querySelectorAll('.item'));}
  function visibles(){return items().filter(function(b){return !b.parentNode.hidden;});}
  function sugerir(s){propuesta=s||'';txt.placeholder=propuesta?txt.dataset.sugerida.replace('{texto}',function(){return propuesta;}):txt.dataset.base;}
  function armar(si){armado=si;parar.classList.toggle('armado',si);parar.textContent=si?parar.dataset.confirmar:parar.dataset.normal;}

  function aplicar(){
    var ul=lado.querySelector('ul');if(!ul)return;
    var q=filtro.value.trim().toLowerCase(),modo=orden.value,lis=[].slice.call(ul.children),n=0,
        estados=filtroEstado?filtroEstado.split(','):null;
    lis.sort(function(a,b){
      var x=a.firstElementChild.dataset,y=b.firstElementChild.dataset;
      if(modo==='nombre')return x.nombre.localeCompare(y.nombre);
      if(modo==='reciente')return (x.edad-y.edad)||x.nombre.localeCompare(y.nombre);
      return (x.rango-y.rango)||(y.edad-x.edad)||x.nombre.localeCompare(y.nombre);
    });
    lis.forEach(function(li){
      var b=li.firstElementChild,d=b.dataset,
          ok=(!q||d.busca.indexOf(q)>-1)&&(!estados||estados.indexOf(d.estado)>-1);
      li.hidden=!ok;if(ok)n++;
      b.setAttribute('aria-current',d.p===sel?'true':'false');
      ul.appendChild(li);
    });
    [].forEach.call(lado.querySelectorAll('.chip'),function(c){
      c.setAttribute('aria-pressed',c.dataset.filtro===filtroEstado?'true':'false');});
    var nada=$('nada');if(nada)nada.hidden=n>0;
  }

  function elegir(p){
    if(!p||p===sel)return;
    if(sel)borradores[sel]=txt.value;
    sel=p;txt.value=borradores[p]||'';armar(false);sugerir('');cerrarSug();cargarComandos(p);clearTimeout(temporizador);
    history.replaceState(null,'','#'+encodeURIComponent(p));
    vacio.hidden=true;detalle.hidden=false;ficha.innerHTML='';term.innerHTML='';ultimo=null;$('apagado').hidden=true;$('r-error').hidden=true;clearTimeout(tEl);armarEl(false);shReset();
    aplicar();cargarFicha();cargarTerm(true);
    var b=items().filter(function(x){return x.dataset.p===p;})[0];
    if(b)b.scrollIntoView({block:'nearest'});
    enfocar=true;if(!form.hidden)txt.focus({preventScroll:true});
  }

  function cargarLista(){
    return traer('lista').then(function(h){
      var arriba=lado.scrollTop;
      lado.innerHTML=h;aplicar();lado.scrollTop=arriba;
      var nombres=items().map(function(b){return b.dataset.p;});
      if(!sel||nombres.indexOf(sel)<0){
        var pedido=decodeURIComponent(location.hash.slice(1)),v=visibles();
        sel=null;
        if(nombres.indexOf(pedido)>-1)elegir(pedido);
        else if(v.length)elegir(v[0].dataset.p);
        else{detalle.hidden=true;vacio.hidden=false;}
      }
      bien();
    }).catch(mal);
  }
  function cargarFicha(){
    if(!sel)return;var p=sel;
    traer('agente/'+encodeURIComponent(p)).then(function(h){
      if(p!==sel)return;
      var fa=ficha.querySelector('.apodo-form');if(fa&&!fa.hidden)return;
      ficha.innerHTML=h;
      var viva=!!(ficha.firstElementChild&&ficha.firstElementChild.dataset.viva==='1');
      form.hidden=!viva;$('apagado').hidden=viva;shFicha();arFicha();cbFicha();prFicha();pbFicha();taFicha();
      if(enfocar){enfocar=false;if(!form.hidden&&!$('nuevo').open)txt.focus({preventScroll:true});}
    }).catch(mal);
  }
  function cargarTerm(alFondo){
    if(!sel)return;var p=sel,s=window.getSelection();
    if(!alFondo&&String(s).length&&term.contains(s.anchorNode))return;
    fetch('terminal/'+encodeURIComponent(p),{cache:'no-store'}).then(function(r){
      if(!r.ok)throw 0;
      vivo();
      var s=decodeURIComponent(r.headers.get('X-Sugerencia')||'');
      var n=parseInt(r.headers.get('X-Propuestos')||'0',10)||0;
      return r.text().then(function(h){return [h,s,n];});
    }).then(function(par){
      if(p!==sel)return;
      var h=par[0];sugerir(par[1]);shBoton(par[2]);
      if(h===ultimo||pulsando)return;ultimo=h;
      var pegado=alFondo||term.scrollHeight-term.scrollTop-term.clientHeight<40,arriba=term.scrollTop,lado_=term.scrollLeft;
      term.innerHTML=h;
      term.scrollTop=pegado?term.scrollHeight:arriba;term.scrollLeft=lado_;
    }).catch(mal);
  }
  function accion(datos){
    return fetch('/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(datos)})
      .then(function(r){if(r.status===403){location.reload();return false;}if(!r.ok)throw 0;setTimeout(function(){cargarTerm(true);cargarLista();cargarFicha();},500);return true;})
      .catch(function(){mal();return false;});
  }

  lado.addEventListener('click',function(ev){
    var b=ev.target.closest('.item'),c=ev.target.closest('.chip');
    if(b)elegir(b.dataset.p);
    else if(c){filtroEstado=c.dataset.filtro;aplicar();}
  });
  term.addEventListener('pointerdown',function(){pulsando=true;});
  document.addEventListener('pointerup',function(){setTimeout(function(){pulsando=false;},150);});
  filtro.addEventListener('input',aplicar);
  orden.addEventListener('change',function(){localStorage.setItem('torre.orden',orden.value);aplicar();});
  $('reanudar').addEventListener('click',function(){
    var b=$('reanudar'),er=$('r-error'),p=sel;
    if(!p||b.disabled)return;
    er.hidden=true;b.disabled=true;b.textContent=b.dataset.ocupado;
    fetch('/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify({proyecto:p,reanudar:true})})
      .then(function(r){if(r.status===403){location.reload();}return r.text().then(function(m){if(!r.ok)throw m;});})
      .then(function(){enfocar=true;return cargarLista();}).then(function(){cargarFicha();cargarTerm(true);})
      .catch(function(m){er.textContent=(typeof m==='string'&&m)?m:er.dataset.generico;er.hidden=false;})
      .then(function(){b.disabled=false;b.textContent=b.dataset.normal;});
  });
  var bEl=$('eliminar'),tEl=null;
  function armarEl(si){bEl.classList.toggle('armado',si);bEl.textContent=si?bEl.dataset.confirmar:bEl.dataset.normal;}
  bEl.addEventListener('click',function(){
    var er=$('r-error'),p=sel;
    if(!p)return;
    clearTimeout(tEl);
    if(!bEl.classList.contains('armado')){armarEl(true);tEl=setTimeout(function(){armarEl(false);},5000);return;}
    armarEl(false);er.hidden=true;
    fetch('/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify({proyecto:p,eliminar:true})})
      .then(function(r){if(r.status===403){location.reload();}return r.text().then(function(m){if(!r.ok)throw m;});})
      .then(function(){delete borradores[p];history.replaceState(null,'','#');return cargarLista();})
      .catch(function(m){er.textContent=(typeof m==='string'&&m)?m:er.dataset.generico;er.hidden=false;});
  });
  $('reintentar').addEventListener('click',function(){cargarLista().then(function(){cargarFicha();cargarTerm(true);});});
  $('menor').addEventListener('click',function(){letra(-1);});
  $('mayor').addEventListener('click',function(){letra(1);});
  form.addEventListener('submit',function(ev){
    ev.preventDefault();
    var v=txt.value;if(!sel||!v.trim())return;
    txt.value='';borradores[sel]='';accion({proyecto:sel,texto:v});
  });
  // ── Adjuntos: soltar o pegar archivos (se guarda una copia y se inserta su ruta) y
  // explorador para insertar la ruta real de un archivo o carpeta.
  var adj=$('ayuda-adjunto');
  function pedir(datos,ruta){
    return fetch(ruta||'/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(datos)})
      .then(function(r){if(r.status===403&&!datos.explorar){location.reload();}return r.text().then(function(m){if(!r.ok)throw m;return m;});});
  }
  function citar(ruta){return ruta.indexOf(' ')>-1?"'"+ruta+"'":ruta;}
  function insertar(texto){
    var a=txt.selectionStart,b=txt.selectionEnd,v=txt.value,antes=v.slice(0,a),despues=v.slice(b);
    if(antes&&!/ $/.test(antes))antes+=' ';
    txt.value=antes+texto+' '+despues;
    var c=(antes+texto+' ').length;txt.focus();txt.setSelectionRange(c,c);cerrarSug();
  }
  function avisoAdj(clave,nombre){adj.textContent=(adj.dataset[clave]||'').replace('{nombre}',function(){return nombre||'';});adj.hidden=false;}
  function subir(archivos){
    if(!sel||!archivos.length)return;
    var p=sel,cola=[].slice.call(archivos);
    avisoAdj('subiendo');
    (function siguiente(){
      var f=cola.shift();
      if(!f){adj.hidden=true;return;}
      if(f.size>25*1024*1024){avisoAdj('grande',f.name);return;}
      fetch('/api/adjunto/'+encodeURIComponent(p),{method:'POST',cache:'no-store',
        headers:{'X-Panel-Token':token,'X-Idioma':lang,'X-Nombre':encodeURIComponent(f.name),'Content-Type':'application/octet-stream'},body:f})
        .then(function(r){return r.text().then(function(m){if(!r.ok)throw m;return m;});})
        .then(function(ruta){if(p===sel)insertar(citar(ruta));siguiente();})
        .catch(function(){avisoAdj('error',f.name);});
    })();
  }
  var ex=$('explorar'),exL=$('ex-lista'),exR=$('ex-ruta'),exE=$('ex-error'),exActual=null,exElegir=null;
  // Cada apertura fija su modo: alElegir (si se pasa) pone el explorador en modo carpeta: sin archivos y entregando la ruta a esa función.
  function abrirExplorar(ruta,alElegir){
    exElegir=alElegir||null;
    var modoCarpeta=!!exElegir;
    $('ex-t').textContent=$('ex-t').dataset[modoCarpeta?'carpeta':'normal'];
    $('ex-nota').textContent=$('ex-nota').dataset[modoCarpeta?'carpeta':'normal'];
    pedir({explorar:true,ruta:ruta||exActual||null}).then(function(m){
      var d=JSON.parse(m);exActual=d.ruta;exR.textContent=d.ruta;exL.textContent='';exE.hidden=true;
      function fila(nombre,tipo,destino){
        var li=document.createElement('li'),b=document.createElement('button');
        b.type='button';b.className='ex-'+tipo;b.textContent=nombre;b.dataset.tipo=tipo;b.dataset.destino=destino;
        li.appendChild(b);exL.appendChild(li);
      }
      if(d.padre)fila('..','carpeta',d.padre);
      d.carpetas.forEach(function(n){fila(n+'/','carpeta',d.ruta+'/'+n);});
      if(!modoCarpeta)d.archivos.forEach(function(n){fila(n,'archivo',d.ruta+'/'+n);});
      if(!ex.open)ex.showModal();
    }).catch(function(m){
      if(ruta&&!ex.open&&modoCarpeta){abrirExplorar(null,alElegir);return;}
      exE.textContent=(typeof m==='string'&&m)?m:'';exE.hidden=!exE.textContent;if(!ex.open)mal();});
  }
  $('adjuntar').addEventListener('click',function(){if(sel)abrirExplorar();});
  $('ex-cancelar').addEventListener('click',function(){ex.close();});
  $('ex-usar').addEventListener('click',function(){
    if(!exActual)return;
    ex.close();
    if(exElegir)exElegir(exActual);else insertar(citar(exActual));
  });
  ex.addEventListener('close',function(){exElegir=null;});
  exL.addEventListener('click',function(ev){
    var b=ev.target.closest('button');if(!b)return;
    if(b.dataset.tipo==='carpeta')abrirExplorar(b.dataset.destino,exElegir);
    else{ex.close();insertar(citar(b.dataset.destino));}
  });
  ['dragenter','dragover'].forEach(function(n){form.addEventListener(n,function(ev){
    if(ev.dataTransfer&&[].indexOf.call(ev.dataTransfer.types||[],'Files')>-1){ev.preventDefault();form.classList.add('soltar');}
  });});
  ['dragleave','dragend'].forEach(function(n){form.addEventListener(n,function(){form.classList.remove('soltar');});});
  form.addEventListener('drop',function(ev){
    form.classList.remove('soltar');
    var dt=ev.dataTransfer;if(!dt||[].indexOf.call(dt.types||[],'Files')<0)return;   // texto arrastrado: lo inserta el navegador
    ev.preventDefault();
    var archivos=[],carpeta=false,items=dt.items||[];
    for(var i=0;i<items.length;i++){
      if(items[i].kind!=='file')continue;
      var entrada=items[i].webkitGetAsEntry?items[i].webkitGetAsEntry():null;
      if(entrada&&entrada.isDirectory){carpeta=true;continue;}
      var f=items[i].getAsFile();if(f)archivos.push(f);
    }
    if(!items.length)archivos=[].slice.call(dt.files||[]);
    if(archivos.length)subir(archivos);
    if(carpeta){avisoAdj('carpeta');abrirExplorar();}
  });
  txt.addEventListener('paste',function(ev){
    var f=ev.clipboardData&&ev.clipboardData.files;
    if(f&&f.length){ev.preventDefault();subir(f);}
  });

  // ── Dictado: mantener presionada la barra espaciadora (con la caja vacía) o el botón.
  // Usa el reconocimiento de voz del navegador; el texto queda en la caja, no se envía solo.
  // El micrófono puede elegirse en Configuración › Agentes (se guarda en este navegador): el
  // predeterminado de Chrome puede ser uno que no entrega audio, p. ej. el de un iPhone por Continuidad.
  var Rec=window.SpeechRecognition||window.webkitSpeechRecognition,mic=$('dictar'),ayudaVoz=$('ayuda-dictado'),
      rec=null,dictando=false,esperaVoz=null,baseVoz='',flujo=null,soltado=false,oyo=false,turnoVoz=0,sinFoco=false;
  if(!Rec)mic.hidden=true;
  function soltarMic(){if(flujo){flujo.getTracks().forEach(function(x){x.stop();});flujo=null;}}
  function abrirMic(){
    var id=localStorage.getItem('torre.mic')||'';
    if(!id||!navigator.mediaDevices||!navigator.mediaDevices.getUserMedia)return Promise.resolve(null);
    return navigator.mediaDevices.getUserMedia({audio:{deviceId:{exact:id}}}).catch(function(){return null;});
  }
  function finVoz(){rec=null;dictando=false;mic.classList.remove('grabando');sugerir(propuesta);if(!sinFoco)txt.focus();reanudarEscucha();}
  function idiomaVoz(){
    var n=navigator.language||lang;
    return n.toLowerCase().indexOf(lang)===0?n:document.documentElement.dataset.voz;
  }
  function empezarVoz(){
    if(!Rec||dictando||!sel)return;
    dictando=true;soltado=false;oyo=false;pausarEscucha();
    var mio=++turnoVoz;
    baseVoz=txt.value?txt.value.replace(/ *$/,' '):'';
    mic.classList.add('grabando');ayudaVoz.hidden=true;txt.placeholder=txt.dataset.escuchando;
    abrirMic().then(function(s){
      if(mio!==turnoVoz){if(s)s.getTracks().forEach(function(x){x.stop();});return;}   // este dictado ya se abortó
      if(soltado){if(s)s.getTracks().forEach(function(x){x.stop();});finVoz();return;}
      flujo=s;
      rec=new Rec();rec.lang=idiomaVoz();rec.continuous=true;rec.interimResults=true;
      rec.onaudiostart=function(){oyo=true;};
      rec.onresult=function(ev){
        var dicho='';
        for(var i=0;i<ev.results.length;i++)dicho+=ev.results[i][0].transcript;
        txt.value=baseVoz+dicho.replace(/^ +/,'');
      };
      rec.onerror=function(ev){
        if(ev.error==='not-allowed'||ev.error==='service-not-allowed'){ayudaVoz.textContent=ayudaVoz.dataset.permiso;ayudaVoz.hidden=false;}
      };
      rec.onend=function(){
        // Terminó sola, sin que llegara audio y sin que soltaras: el micrófono no entrega sonido.
        if(!oyo&&!soltado&&ayudaVoz.hidden){ayudaVoz.textContent=ayudaVoz.dataset.sinaudio;ayudaVoz.hidden=false;}
        soltarMic();finVoz();
      };
      var pista=flujo&&flujo.getAudioTracks()[0];
      try{
        if(pista){try{rec.start(pista);}catch(e){rec.start();}}else rec.start();
      }catch(e){soltarMic();finVoz();}
    });
  }
  // Deja el dictado apagado pase lo que pase. Sin esto, un `keyup` perdido (la ventana cambia de foco
  // con la barra pulsada) o un reconocimiento que nunca avisa dejaban la caja sin poder escribir espacios.
  function abortarVoz(){if(esperaVoz&&esperaVoz!=='activo')clearTimeout(esperaVoz);esperaVoz=null;soltado=true;if(rec){rec.onend=null;try{rec.abort();}catch(e){}}soltarMic();turnoVoz++;if(dictando){sinFoco=true;finVoz();sinFoco=false;}}
  function terminarVoz(){soltado=true;if(rec&&dictando){var r=rec;try{rec.stop();}catch(e){}setTimeout(function(){if(dictando&&rec===r)abortarVoz();},2000);}}
  mic.addEventListener('pointerdown',function(ev){ev.preventDefault();txt.focus();empezarVoz();});
  ['pointerup','pointerleave','pointercancel'].forEach(function(n){mic.addEventListener(n,terminarVoz);});
  txt.addEventListener('keydown',function(ev){
    if(ev.key!==' '||ev.altKey||ev.metaKey||ev.ctrlKey||!Rec)return;
    // Una pulsación nueva con el dictado puesto significa que se quedó atascado: se apaga y la tecla sigue.
    if((dictando||esperaVoz)&&!ev.repeat)abortarVoz();
    if(dictando||esperaVoz){ev.preventDefault();ev.stopImmediatePropagation();return;}
    if(txt.value!=='')return;                 // con texto, la barra espaciadora escribe un espacio
    ev.preventDefault();ev.stopImmediatePropagation();
    esperaVoz=setTimeout(function(){esperaVoz='activo';empezarVoz();},300);
  });
  txt.addEventListener('blur',function(){if(dictando||esperaVoz)abortarVoz();});
  window.addEventListener('blur',function(){if(dictando||esperaVoz)abortarVoz();});
  document.addEventListener('visibilitychange',function(){if(document.hidden&&(dictando||esperaVoz))abortarVoz();});
  txt.addEventListener('keyup',function(ev){
    if(ev.key!==' ')return;
    if(esperaVoz&&esperaVoz!=='activo')clearTimeout(esperaVoz);
    esperaVoz=null;terminarVoz();
  });

  // ── Autocompletado de comandos «/» del motor, del proyecto y del usuario
  var sug=$('sugerencias'),catalogo={},visiblesSug=[],activo=0;
  function cargarComandos(p){
    if(catalogo[p])return;
    catalogo[p]=[];
    fetch('comandos/'+encodeURIComponent(p),{cache:'no-store'}).then(function(r){if(!r.ok)throw 0;return r.json();})
      .then(function(l){catalogo[p]=l;pintarSug();}).catch(function(){delete catalogo[p];});
  }
  function cerrarSug(){sug.hidden=true;visiblesSug=[];}
  function marcarSug(){
    [].forEach.call(sug.children,function(li,i){li.setAttribute('aria-selected',i===activo?'true':'false');});
    if(sug.children[activo])sug.children[activo].scrollIntoView({block:'nearest'});
  }
  function pintarSug(){
    var v=txt.value;
    if(!sel||!/^[/][A-Za-z0-9_.:-]*$/.test(v)){cerrarSug();return;}
    cargarComandos(sel);
    var q=v.toLowerCase(),todos=catalogo[sel]||[];
    var empiezan=todos.filter(function(c){return c.c.toLowerCase().indexOf(q)===0;}),
        contienen=todos.filter(function(c){return c.c.toLowerCase().indexOf(q)!==0&&c.c.toLowerCase().indexOf(q.slice(1))>0;});
    visiblesSug=empiezan.concat(contienen).slice(0,40);
    if(!visiblesSug.length){cerrarSug();return;}
    sug.textContent='';
    visiblesSug.forEach(function(c,i){
      var li=document.createElement('li'),b=document.createElement('b'),d=document.createElement('span'),o=document.createElement('small');
      li.setAttribute('role','option');li.dataset.i=i;
      b.textContent=c.c;d.textContent=c.d||'';o.textContent=sug.dataset[c.o]||'';
      li.appendChild(b);li.appendChild(d);li.appendChild(o);sug.appendChild(li);
    });
    activo=Math.min(activo,visiblesSug.length-1);if(activo<0)activo=0;
    sug.hidden=false;marcarSug();
  }
  function aceptarSug(i){
    var c=visiblesSug[i];if(!c)return;
    txt.value=c.c+' ';cerrarSug();txt.focus();
  }
  txt.addEventListener('input',function(){activo=0;pintarSug();});
  txt.addEventListener('blur',function(){setTimeout(cerrarSug,150);});
  sug.addEventListener('mousedown',function(ev){
    var li=ev.target.closest('li');if(li){ev.preventDefault();aceptarSug(+li.dataset.i);}
  });
  txt.addEventListener('keydown',function(ev){
    if(sug.hidden||ev.isComposing)return;
    if(ev.key==='ArrowDown'||ev.key==='ArrowUp'){
      activo=(activo+(ev.key==='ArrowDown'?1:visiblesSug.length-1))%visiblesSug.length;marcarSug();
    }else if(ev.key==='Tab'||ev.key==='Enter'){aceptarSug(activo);
    }else if(ev.key==='Escape'){cerrarSug();
    }else return;
    ev.preventDefault();ev.stopImmediatePropagation();
  });

  txt.addEventListener('keydown',function(ev){
    if(ev.isComposing||ev.altKey||ev.metaKey||ev.ctrlKey)return;
    if(ev.key==='Enter'&&!ev.shiftKey){
      ev.preventDefault();
      if(txt.value.trim()!=='')form.requestSubmit();
      else if(sel){txt.value='';accion({proyecto:sel,tecla:'Enter'});}
      return;
    }
    if(txt.value!=='')return;
    if(ev.key==='Tab'&&!ev.shiftKey&&propuesta){ev.preventDefault();txt.value=propuesta;return;}
    var k={ArrowUp:'Up',ArrowDown:'Down',Escape:'Escape'}[ev.key];
    // Con un menú abierto (el agente te necesita), 1-3 eligen la opción sin salir de la caja.
    if(!k&&/^[123]$/.test(ev.key)&&ficha.querySelector('.e-te_necesita'))k=ev.key;
    if(k&&sel){ev.preventDefault();accion({proyecto:sel,tecla:k});}
  });
  term.addEventListener('keydown',function(ev){
    if(ev.altKey||ev.metaKey||ev.ctrlKey||!sel)return;
    var k={ArrowUp:'Up',ArrowDown:'Down',Escape:'Escape',Enter:'Enter','1':'1','2':'2','3':'3'}[ev.key];
    if(k){ev.preventDefault();accion({proyecto:sel,tecla:k});}
  });
  form.addEventListener('click',function(ev){
    var b=ev.target.closest('button');
    if(!b||b.type==='submit'||!sel)return;
    if(b.dataset.tecla){accion({proyecto:sel,tecla:b.dataset.tecla});return;}
    if(b===parar){
      clearTimeout(temporizador);
      if(armado){armar(false);accion({proyecto:sel,detener:true});}
      else{armar(true);temporizador=setTimeout(function(){armar(false);},5000);}
    }
  });
  document.addEventListener('keydown',function(ev){
    if(!ev.altKey||(ev.key!=='ArrowDown'&&ev.key!=='ArrowUp'))return;
    if(mq.matches&&shAbierto)return;
    var v=visibles();if(!v.length)return;
    ev.preventDefault();
    var i=v.map(function(b){return b.dataset.p;}).indexOf(sel);
    i=ev.key==='ArrowDown'?Math.min(v.length-1,i+1):Math.max(0,i<0?0:i-1);
    elegir(v[i].dataset.p);
  });

  // ── Configuración global y ajustes por agente (ajAgente=null → global)
  var aj=$('ajustes'),ajAgente=null,ajE=$('aj-error'),ajTablero='';
  var pestanas=[].slice.call(aj.querySelectorAll('[data-pestana]'));
  function mostrarPestana(nombre,foco){
    pestanas.forEach(function(b){
      var activa=b.dataset.pestana===nombre;
      b.setAttribute('aria-selected',activa?'true':'false');b.tabIndex=activa?0:-1;
      $(b.getAttribute('aria-controls')).hidden=!activa;
      if(activa&&foco)b.focus();
    });
    if(nombre==='celular')celCargar();
  }
  // ── Ajustes › Celular: ligar con QR, dirección pública de la puerta móvil y celulares ligados
  var celL=$('cel-lista'),celA=$('cel-aviso'),celN=0;
  function celPedir(d){
    return pedir(d,'/api/celular').then(function(m){return JSON.parse(m);},
      function(m){var j={};try{j=JSON.parse(m);}catch(ex){}throw j.mensaje||celL.dataset.error;});
  }
  function celAviso(m){celA.textContent=typeof m==='string'?m:'';celA.hidden=!celA.textContent;}
  function celPintar(d){
    var dia=function(s){return s?new Date(s*1000).toLocaleDateString(lang):'—';};
    if(document.activeElement!==$('cel-direccion'))$('cel-direccion').value=d.direccion||'';
    $('cel-sin-direccion').hidden=!!d.direccion;
    celN=d.dispositivos.length;celL.textContent='';
    if(!celN){var v=document.createElement('li');v.className='tenue';v.textContent=celL.dataset.vacio;celL.appendChild(v);}
    d.dispositivos.forEach(function(x){
      var li=document.createElement('li'),n=document.createElement('span'),b=document.createElement('button');
      n.textContent=x.nombre+' · '+celL.dataset.fila.replace('{alta}',dia(x.alta)).replace('{uso}',dia(x.ultimo_uso));
      b.type='button';b.className='b';b.textContent=celL.dataset.quitar;
      b.addEventListener('click',function(){
        if(b.dataset.armado!=='1'){   // segundo clic para quitar: revocar no se deshace
          b.dataset.armado='1';b.textContent=celL.dataset.confirma;
          setTimeout(function(){b.dataset.armado='';b.textContent=celL.dataset.quitar;},3000);return;
        }
        celPedir({op:'quitar',id:x.id}).then(celPintar,celAviso);
      });
      li.appendChild(n);li.appendChild(b);celL.appendChild(li);
    });
  }
  function celCargar(){celAviso('');$('cel-nuevo').hidden=true;celPedir({op:'estado'}).then(celPintar,celAviso);}
  $('cel-ligar').addEventListener('click',function(){
    celAviso('');
    celPedir({op:'ligar'}).then(function(d){
      // El QR llega como SVG del servidor: se analiza como documento aparte y se importa el nodo, sin innerHTML.
      var q=$('cel-qr'),doc=d.svg?new DOMParser().parseFromString(d.svg,'image/svg+xml'):null;
      q.textContent='';q.hidden=!doc;
      if(doc&&doc.documentElement.nodeName==='svg')q.appendChild(document.importNode(doc.documentElement,true));
      $('cel-enlace').textContent=d.enlace;$('cel-codigo').textContent=d.codigo;
      $('cel-caduca').textContent=$('cel-caduca').dataset.texto.replace('{min}',d.minutos);
      celPintar(d);$('cel-nuevo').hidden=false;
    },celAviso);
  });
  $('cel-guardar-direccion').addEventListener('click',function(){
    celAviso('');
    celPedir({op:'direccion',valor:$('cel-direccion').value}).then(function(d){$('cel-nuevo').hidden=true;celPintar(d);},celAviso);
  });
  // Con el QR a la vista, la lista se refresca sola: al ligarse el celular aparece y el QR se retira.
  setInterval(function(){
    if(!aj.open||$('pan-celular').hidden||$('cel-nuevo').hidden)return;
    var antes=celN;
    celPedir({op:'estado'}).then(function(d){if(d.dispositivos.length>antes)$('cel-nuevo').hidden=true;celPintar(d);},function(){});
  },3000);
  // Las ayudas del formulario van plegadas; «Ver detalle» las muestra y se recuerda en este navegador.
  var ajDet=$('aj-ver-detalle');
  function ajDetalle(si){$('ajustes').classList.toggle('detalle',si);ajDet.setAttribute('aria-expanded',si?'true':'false');ajDet.textContent=si?ajDet.dataset.ocultar:ajDet.dataset.ver;}
  ajDetalle(localStorage.getItem('torre.ajustes.detalle')==='1');
  ajDet.addEventListener('click',function(){var si=!$('ajustes').classList.contains('detalle');ajDetalle(si);localStorage.setItem('torre.ajustes.detalle',si?'1':'0');});
  $('aj-pestanas').addEventListener('click',function(ev){var b=ev.target.closest('[data-pestana]');if(b)mostrarPestana(b.dataset.pestana,false);});
  $('aj-pestanas').addEventListener('keydown',function(ev){
    var i=pestanas.indexOf(document.activeElement);if(i<0)return;
    var j={ArrowRight:(i+1)%pestanas.length,ArrowLeft:(i+pestanas.length-1)%pestanas.length,Home:0,End:pestanas.length-1}[ev.key];
    if(j===undefined)return;
    ev.preventDefault();mostrarPestana(pestanas[j].dataset.pestana,true);
  });
  function leerConfig(agente){
    return fetch('/api/config'+(agente?'/'+encodeURIComponent(agente):''),{cache:'no-store'})
      .then(function(r){if(!r.ok)throw 0;return r.json();});
  }
  var ajCarpeta0={modo:null,ruta:''};
  function estadoCarpeta(){
    var r=document.querySelector('input[name=aj-cmodo]:checked');
    return {modo:r?r.value:null,ruta:$('aj-carpeta').value.trim()};
  }
  function rellenarCarpeta(cp){
    var r=document.querySelector('input[name=aj-cmodo]:checked');if(r)r.checked=false;
    if(cp.modo!=='predeterminada')document.querySelector('input[name=aj-cmodo][value='+cp.modo+']').checked=true;
    $('aj-carpeta').value=cp.modo==='carpeta'?cp.valor:(cp.base||'');
    $('aj-c-sugerida').hidden=cp.modo!=='predeterminada';
    $('aj-c-aviso').hidden=cp.disponible||cp.modo==='ninguna';
    ajCarpeta0=estadoCarpeta();
  }
  function abrirAjustes(agente,pestana){
    leerConfig(agente).then(function(d){
      var c=d.config,modo=agente?'agente':'global';
      ajAgente=agente||null;ajE.hidden=true;
      $('aj-t').textContent=$('aj-t').dataset[modo].replace('{agente}',function(){return agente||'';});
      $('aj-nota').textContent=$('aj-nota').dataset[modo];
      $('aj-motor').value=c.motor;$('aj-autonomia').value=c.autonomia;$('aj-relevo').value=c.relevo||'detalle';
      $('aj-sub').checked=c.subagentes.permitidos;$('aj-submax').value=c.subagentes.max;
      $('aj-submax').disabled=!c.subagentes.permitidos;
      $('aj-semana').value=c.limites.semana;$('aj-sesion').value=c.limites.sesion;
      $('aj-historial').value=c.historial||2000;
      $('aj-auto').checked=c.auto_continuar.activo;$('aj-automax').value=c.auto_continuar.max;
      $('aj-autoespera').value=c.auto_continuar.espera;
      $('aj-automax').disabled=$('aj-autoespera').disabled=!c.auto_continuar.activo;
      $('aj-pestanas').hidden=!!agente;
      $('aj-reglas-sec').hidden=!!agente;
      if(!agente){
        $('aj-tope').value=c.tope_revision||0;
        ajTablero=d.tablero||'';$('aj-tablero').value=ajTablero;
        rellenarCarpeta(d.carpeta_proyectos);
        rellenarCola(d);
        $('aj-reglas').value=d.reglas||'';
      }
      rellenarMic();
      $('aj-voz').checked=localStorage.getItem('torre.voz')==='1';
      $('aj-voz-habla').checked=localStorage.getItem('torre.voz.habla')!=='0';
      $('aj-voz-ver').checked=localStorage.getItem('torre.voz.ver')==='1';
      mostrarPestana(pestana||'agentes',!!pestana);
      aj.showModal();
    }).catch(mal);
  }
  function rellenarCola(d){
    var l=$('aj-cola-lista'),c=d.cola||{proyectos:[],max_agentes:1},ps=d.proyectos_cola||[];
    l.textContent='';
    if(!ps.length){var v=document.createElement('p');v.className='tenue';v.textContent=l.dataset.vacio;l.appendChild(v);}
    ps.forEach(function(n){
      var lb=document.createElement('label'),i=document.createElement('input');
      lb.className='fila';i.type='checkbox';i.value=n;i.checked=c.proyectos.indexOf(n)>=0;
      lb.appendChild(i);lb.appendChild(document.createTextNode(' '+n));l.appendChild(lb);
    });
    $('aj-cola-max').value=c.max_agentes||1;
  }
  function rellenarMic(){
    var s=$('aj-mic'),act=localStorage.getItem('torre.mic')||'';
    if(!navigator.mediaDevices||!navigator.mediaDevices.enumerateDevices){s.disabled=true;return;}
    navigator.mediaDevices.enumerateDevices().then(function(l){
      while(s.options.length>1)s.remove(1);
      l.filter(function(d){return d.kind==='audioinput'&&d.deviceId&&d.deviceId!=='default';}).forEach(function(d,n){
        var o=document.createElement('option');o.value=d.deviceId;o.textContent=d.label||('🎙 '+(n+1));s.appendChild(o);
      });
      s.value=act;if(s.value!==act)s.value='';
    }).catch(function(){});
  }
  $('abrir-config').addEventListener('click',function(){abrirAjustes(null);});
  $('aviso-carpeta-abrir').addEventListener('click',function(){abrirAjustes(null,'proyectos');});
  ficha.addEventListener('click',function(ev){if(ev.target.closest('[data-ajustes]')&&sel)abrirAjustes(sel);});
  // Apodo del agente: un nombre corto y único que también reconoce la voz.
  function apodoCerrar(fa){fa.hidden=true;var b=ficha.querySelector('[data-apodo-editar]');if(b){b.setAttribute('aria-expanded','false');b.focus();}cargarFicha();}
  ficha.addEventListener('click',function(ev){
    var fa=ficha.querySelector('.apodo-form'),b=ev.target.closest('[data-apodo-editar]');if(!fa)return;
    if(b){
      if(!fa.hidden){apodoCerrar(fa);return;}
      fa.hidden=false;b.setAttribute('aria-expanded','true');var i=fa.querySelector('input');i.focus();i.select();
    }
    else if(ev.target.closest('[data-apodo-cancelar]'))apodoCerrar(fa);
  });
  ficha.addEventListener('keydown',function(ev){var fa=ev.target.closest('.apodo-form');if(fa&&ev.key==='Escape'){ev.preventDefault();apodoCerrar(fa);}});
  ficha.addEventListener('submit',function(ev){
    var fa=ev.target.closest('.apodo-form');if(!fa)return;ev.preventDefault();
    var err=fa.querySelector('.apodo-error');
    fetch('/api/apodo',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},
      body:JSON.stringify({agente:sel,apodo:fa.querySelector('input').value})})
      .then(function(r){
        if(r.status===403){location.reload();return;}
        return r.json().then(function(d){
          if(r.ok){fa.hidden=true;cargarLista();cargarFicha();}
          else{err.textContent=d.mensaje||'';err.hidden=false;}
        });
      }).catch(mal);
  });
  $('aj-sub').addEventListener('change',function(){$('aj-submax').disabled=!$('aj-sub').checked;});
  $('aj-auto').addEventListener('change',function(){$('aj-automax').disabled=$('aj-autoespera').disabled=!$('aj-auto').checked;});
  ficha.addEventListener('click',function(ev){
    var b=ev.target.closest('[data-auto-cancelar]');
    if(b)accion({auto_cancelar:b.dataset.autoCancelar});
  });
  $('aj-cancelar').addEventListener('click',function(){aj.close();});
  $('aj-carpeta').addEventListener('input',function(){document.querySelector('input[name=aj-cmodo][value=carpeta]').checked=true;});
  $('aj-elegir').addEventListener('click',function(){
    abrirExplorar($('aj-carpeta').value.trim()||undefined,function(ruta){
      $('aj-carpeta').value=ruta;document.querySelector('input[name=aj-cmodo][value=carpeta]').checked=true;
    });
  });
  // Las casillas de voz son de este navegador y se aplican al marcarlas, sin esperar a Guardar
  // (el clic cuenta como gesto para que Chrome descargue el idioma).
  $('aj-voz').addEventListener('change',function(){var si=this.checked;localStorage.setItem('torre.voz',si?'1':'0');if(si)activarEscucha();else desactivarEscucha();escuchaBoton();});
  $('aj-voz-habla').addEventListener('change',function(){localStorage.setItem('torre.voz.habla',this.checked?'1':'0');});
  // «Mostrar lo que oye» se aplica al momento, sin esperar a Guardar.
  $('aj-mic').addEventListener('change',function(){
    if(this.value)localStorage.setItem('torre.mic',this.value);else localStorage.removeItem('torre.mic');
    vozSinPista=false;if(vozRec){vozDetener();setTimeout(vozArrancar,300);}
  });
  $('aj-voz-ver').addEventListener('change',function(){localStorage.setItem('torre.voz.ver',this.checked?'1':'0');if(!this.checked)window.vozVisto='';});
  $('form-ajustes').addEventListener('submit',function(ev){
    ev.preventDefault();ajE.hidden=true;
    if($('aj-mic').value)localStorage.setItem('torre.mic',$('aj-mic').value);else localStorage.removeItem('torre.mic');
    var c={motor:$('aj-motor').value,autonomia:$('aj-autonomia').value,relevo:$('aj-relevo').value,
      subagentes:{permitidos:$('aj-sub').checked,max:parseInt($('aj-submax').value,10)||1},
      limites:{semana:parseInt($('aj-semana').value,10)||0,sesion:parseInt($('aj-sesion').value,10)||0},
      historial:parseInt($('aj-historial').value,10)||2000,
      auto_continuar:{activo:$('aj-auto').checked,max:parseInt($('aj-automax').value,10)||3,espera:parseInt($('aj-autoespera').value,10)||45}};
    if(!ajAgente){
      c.tope_revision=parseInt($('aj-tope').value,10)||0;
      var cs=estadoCarpeta();
      if(cs.modo==='carpeta'&&!cs.ruta){
        mostrarPestana('proyectos',true);ajE.textContent=ajE.dataset.sinruta;ajE.hidden=false;return;
      }
      if(cs.modo&&(cs.modo!==ajCarpeta0.modo||cs.ruta!==ajCarpeta0.ruta))c.carpeta_proyectos=cs.modo==='ninguna'?'':cs.ruta;
      c.tablero=$('aj-tablero').value.trim();
      c.cola={proyectos:[].map.call(document.querySelectorAll('#aj-cola-lista input:checked'),function(i){return i.value;}),
        max_agentes:parseInt($('aj-cola-max').value,10)||1};
    }
    fetch('/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},
      body:JSON.stringify(ajAgente?{guardar_config:true,agente:ajAgente,config:c}:{guardar_config:true,agente:null,config:c,reglas:$('aj-reglas').value})})
      .then(function(r){if(r.status===403){location.reload();}return r.text().then(function(m){if(!r.ok)throw m;});})
      .then(function(){
        aj.close();
        if(!ajAgente&&c.tablero!==ajTablero){location.reload();return;}
        if(!ajAgente)leerConfig(null).then(function(d){$('aviso-carpeta').hidden=!d.carpeta_proyectos.elegir;}).catch(function(){});
        cargarFicha();
      })
      .catch(function(m){ajE.textContent=(typeof m==='string'&&m)?m:ajE.dataset.generico;ajE.hidden=false;});
  });

  var dlg=$('nuevo'),nP=$('n-proyecto'),nT=$('n-tarea'),nI=$('n-instr'),nE=$('n-error'),nL=$('n-lanzar'),nF=$('n-forzar');
  var nR=$('n-ruta'),nA=$('n-aviso-git'),OTRA='__otra__',revisada=null;
  function pedirRuta(){return nP.hidden||nP.value===OTRA;}
  // La ruta se pide cuando no hay carpeta de proyectos o se eligió «Otro repositorio».
  function ajustarNuevo(){
    var r=pedirRuta();
    $('n-bloque-ruta').hidden=!r;nR.required=r;nP.required=!nP.hidden;
  }
  // Issues abiertos del proyecto (gh, con red): se piden aparte para no frenar la lista de tareas.
  function cargarIssues(){
    var s=$('n-issue'),d=pedirRuta()?{ruta:nR.value.trim()}:{proyecto:nP.value};
    s.disabled=true;s.innerHTML='';
    if(!(d.ruta||d.proyecto))return;
    var clave=JSON.stringify(d);s.dataset.clave=clave;
    function opcion(v,txt){var o=document.createElement('option');o.value=v;o.textContent=txt;s.appendChild(o);}
    opcion('',s.dataset.cargando);
    pedir(d,'/api/issues').then(function(m){
      if(s.dataset.clave!==clave)return;
      var j=JSON.parse(m);
      s.innerHTML='';opcion('',s.dataset.ninguno);
      j.issues.forEach(function(i){opcion(String(i.numero),'#'+i.numero+' · '+i.titulo);});
      s.disabled=!j.issues.length;
    }).catch(function(m){
      if(s.dataset.clave!==clave)return;
      var j={};try{j=JSON.parse(m);}catch(x){}
      s.innerHTML='';opcion('',j.mensaje||s.dataset.ninguno);
    });
  }
  $('n-issue').addEventListener('change',function(){if(this.value)nT.value='libre';});
  nT.addEventListener('change',function(){if(nT.value!=='libre')$('n-issue').value='';});
  function cargarTareas(){
    nT.disabled=true;nT.innerHTML='';nE.hidden=true;nA.hidden=true;revisada=null;cargarIssues();
    if(pedirRuta()){
      var ruta=nR.value.trim();
      if(!ruta)return;
      pedir({revisar_ruta:true,ruta:ruta}).then(function(m){
        var d=JSON.parse(m);
        if(nR.value.trim()!==ruta)return;
        revisada={ruta:ruta,git:d.git};
        nT.innerHTML=d.opciones;nT.disabled=false;
        if(!d.git){nA.textContent=d.archivos?nA.dataset.archivos.replace('{n}',function(){return d.archivos;}):nA.dataset.vacia;nA.hidden=false;}
      }).catch(function(m){nE.textContent=(typeof m==='string'&&m)?m:nE.dataset.generico;nE.hidden=false;});
    }else if(nP.value){
      traer('tareas/'+encodeURIComponent(nP.value)).then(function(h){nT.innerHTML=h;nT.disabled=false;}).catch(mal);
    }
  }
  $('abrir-nuevo').addEventListener('click',function(){
    nE.hidden=true;nA.hidden=true;revisada=null;nT.innerHTML='';nT.disabled=true;nR.value='';$('n-issue').innerHTML='';$('n-issue').disabled=true;
    Promise.all([leerConfig(null).catch(function(){return null;}),traer('carpetas')]).then(function(r){
      var d=r[0],sin=!!d&&!d.carpeta_proyectos.disponible;
      if(d){$('n-motor').value=d.config.motor;$('n-autonomia').value=d.config.autonomia;}
      nP.innerHTML=r[1]+'<option value="'+OTRA+'">'+$('n-lbl-proyecto').dataset.otra+'</option>';
      nP.hidden=sin;$('n-lbl-proyecto').hidden=sin;$('n-sin-carpeta').hidden=!sin;
      nP.value=sin?OTRA:'';ajustarNuevo();dlg.showModal();(sin?nR:nP).focus();
    }).catch(mal);
  });
  nP.addEventListener('change',function(){ajustarNuevo();cargarTareas();});
  nR.addEventListener('change',cargarTareas);
  $('n-elegir').addEventListener('click',function(){
    abrirExplorar(nR.value.trim()||undefined,function(ruta){nR.value=ruta;cargarTareas();});
  });
  $('n-cancelar').addEventListener('click',function(){dlg.close();});
  $('form-nuevo').addEventListener('submit',function(ev){
    ev.preventDefault();
    if(nL.disabled)return;
    var destino=pedirRuta()?{ruta:nR.value.trim()}:{proyecto:nP.value},p=destino.proyecto||destino.ruta;
    if(!p)return;
    if(destino.ruta&&revisada&&revisada.ruta===destino.ruta&&!revisada.git)destino.iniciar_git=true;
    nE.hidden=true;nL.disabled=true;nL.textContent=nL.dataset.ocupado;
    fetch('/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},
      body:JSON.stringify(Object.assign({lanzar:true,tarea:nT.value||'libre',instruccion:nI.value,issue:$('n-issue').value?parseInt($('n-issue').value,10):undefined,forzar:nF.checked,motor:$('n-motor').value,autonomia:$('n-autonomia').value},destino))})
      .then(function(r){if(r.status===403){location.reload();}return r.text().then(function(m){if(!r.ok)throw m;return m;});})
      .then(function(m){p=m||p;dlg.close();nI.value='';nF.checked=false;return cargarLista();})
      .then(function(){elegir(p);})
      .catch(function(m){nE.textContent=(typeof m==='string'&&m)?m:nE.dataset.generico;nE.hidden=false;})
      .then(function(){nL.disabled=false;nL.textContent=nL.dataset.normal;});
  });

  // ── Terminal propia del agente y comandos que propone. Nada se ejecuta sin un clic;
  // la cola envia de uno en uno, siempre al agente que estaba elegido al empezarla.
  var shSec=$('shell'),shTerm=$('sh-term'),shProps=$('sh-props'),shCerr=$('sh-cerrada'),shErr=$('sh-error'),shForm=$('sh-form'),
      shInput=$('sh-input'),bTerm=$('b-term'),bEj=$('b-ejecutar'),pEj=$('p-ejecutar'),pCan=$('p-cancelar'),pEst=$('p-estado'),
      bCer=$('sh-cerrar'),shAbierto=false,shTimer=null,shUltimo=null,propsHtml=null,marcados={},cola=[],colaId=0,colaAg=null,colaN=0,
      armadoEj=false,tArm=null,tCer=null,tArmado=0,pideFoco=false,pestNum=0,
      lat=$('lateral'),pest=$('sh-pestana'),pestN=$('sh-pestana-n'),sep=$('sh-sep'),plegar=$('sh-plegar'),
      mq=matchMedia('(max-width:820px)'),shOrigen=null,arrastrando=false,
      ancho=+localStorage.getItem('torre.sh.ancho')||480,anchoAct=ancho,
      prefAbierto=localStorage.getItem('torre.sh.abierto')==='1';
  function shPref(){return prefAbierto||localStorage.getItem('torre.sh.abierto')==='1';}
  function shPeticion(datos){
    return fetch('/api/accion',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(datos)})
      .then(function(r){if(r.status===403){location.reload();}return r.text().then(function(m){return {ok:r.ok,status:r.status,msg:m};});});
  }
  function shOp(op,extra){
    var d={shell:sel,op:op};for(var k in extra)d[k]=extra[k];
    return shPeticion(d).then(function(r){
      if(r.ok)shErr.hidden=true;else{shErr.textContent=r.msg||shErr.dataset.generico;shErr.hidden=false;}
      return r;
    },function(){mal();return {ok:false};});
  }
  function shFicha(){
    var f=ficha.firstElementChild,wt=f?(f.dataset.wt||''):'',c=$('sh-carpeta');
    bTerm.hidden=!wt;lat.hidden=!wt;
    c.textContent=wt?c.dataset.plantilla.replace('{ruta}',function(){return wt;}):'';
    if(!wt){
      if(shAbierto){var dentro=shSec.contains(document.activeElement);shMostrar(false);if(dentro)shDevolverFoco();}
    }
    else if(shPref()&&!shAbierto&&!mq.matches)shMostrar(true);
  }
  function shBoton(n){
    bEj.hidden=!n;bEj.textContent=bEj.dataset.plantilla.replace('{n}',n);
    pestN.hidden=!n;pestN.textContent=n;pestNum=n;shPestana();
  }
  function shPestana(){
    var cur=cola.length>0,t=cur?pest.dataset.cola.replace('{n}',colaN-cola.length+1).replace('{m}',colaN)
      :pestNum?pest.dataset.plantilla.replace('{n}',pestNum):pest.dataset.vacia;
    pest.setAttribute('aria-label',t);pest.title=cur?t:'';pest.classList.toggle('en-cola',cur);
  }
  function shModal(){
    var m=mq.matches&&shAbierto;
    if(m){shSec.setAttribute('role','dialog');shSec.setAttribute('aria-modal','true');}
    else{shSec.removeAttribute('role');shSec.removeAttribute('aria-modal');}
    [document.querySelector('.app > aside'),document.querySelector('main')].forEach(function(el){
      if(!el)return;if(m)el.setAttribute('inert','');else el.removeAttribute('inert');});
  }
  function shDevolverFoco(){
    var d=[shOrigen,bTerm,term].filter(function(x){return x&&x.isConnected&&!x.hidden;})[0];
    if(d)d.focus({preventScroll:true});
  }
  function shMostrar(si,o){
    o=o||{};var antes=shAbierto;
    shAbierto=si;shSec.hidden=!si;pest.hidden=si;
    if(si&&arAbierto)arMostrar(false);
    if(si&&cbAbierto)cbMostrar(false);
    if(si&&prAbierto)prMostrar(false);
    if(si&&pbAbierto)pbMostrar(false);
    if(si&&taAbierto)taMostrar(false);
    [bTerm,pest,plegar].forEach(function(x){x.setAttribute('aria-expanded',si?'true':'false');});
    if(o.usuario){prefAbierto=si;localStorage.setItem('torre.sh.abierto',si?'1':'0');}
    shModal();
    clearInterval(shTimer);shTimer=null;
    if(si){shTimer=setInterval(shTick,1500);shTick();propsCargar();aplicarAncho(ancho);}
    if(!o.usuario||si===antes)return;
    if(si){pideFoco=true;shFoco();}
    else{pideFoco=false;shDevolverFoco();}
  }
  function shFoco(){(shForm.hidden?$('sh-t'):shInput).focus({preventScroll:true});}
  function shAbrir(origen){
    shOrigen=origen||null;shMostrar(true,{usuario:true});
    return shOp('abrir').then(function(){
      if(document.activeElement===$('sh-t'))pideFoco=true;
      shTick();
    });
  }
  function shReset(){
    colaId++;cola=[];pCan.hidden=true;pEst.textContent='';marcados={};propsHtml=null;shUltimo=null;
    shProps.innerHTML='';shTerm.innerHTML='';shErr.hidden=true;armarCer(false);armarEj(false);
    shBoton(0);bTerm.hidden=true;
  }
  function aplicarAncho(px,guardar){
    var max=Math.max(320,innerWidth-(mq.matches?0:ladoAct)-420);
    anchoAct=Math.round(Math.min(max,Math.max(320,px)));
    shSec.style.setProperty('--sh-ancho',anchoAct+'px');
    sep.setAttribute('aria-valuenow',anchoAct);sep.setAttribute('aria-valuemax',max);
    sep.setAttribute('aria-valuetext',sep.dataset.texto.replace('{n}',anchoAct));
    if(guardar){ancho=anchoAct;localStorage.setItem('torre.sh.ancho',ancho);}
  }
  function shTick(){
    if(!shAbierto||!sel)return;var p=sel;
    fetch('shell/'+encodeURIComponent(p),{cache:'no-store'}).then(function(r){
      if(!r.ok)throw 0;
      var a=r.headers.get('X-Shell')==='1';
      return r.text().then(function(h){return [h,a];});
    }).then(function(par){
      if(p!==sel||!shAbierto)return;
      var a=document.activeElement,perdido=!a||a===document.body||a===$('sh-t')||a===shInput;
      shCerr.hidden=par[1];shForm.hidden=!par[1];shTerm.hidden=!par[1];
      // El foco se pidio antes de saber si la terminal esta abierta: al ocultarse la caja se perderia.
      if(pideFoco||(a===shInput&&shForm.hidden)){if(perdido)shFoco();pideFoco=false;}
      if(par[0]===shUltimo)return;shUltimo=par[0];
      var pegado=shTerm.scrollHeight-shTerm.scrollTop-shTerm.clientHeight<40;
      shTerm.innerHTML=par[0];if(pegado)shTerm.scrollTop=shTerm.scrollHeight;
    }).catch(mal);
  }
  function propsCargar(){
    if(!shAbierto||!sel)return Promise.resolve();var p=sel;
    return traer('propuestos/'+encodeURIComponent(p)).then(function(h){
      if(p!==sel||!shAbierto)return;
      if(h!==propsHtml){
        propsHtml=h;shProps.innerHTML=h;
        [].forEach.call(shProps.querySelectorAll('li'),function(li){
          var c=li.querySelector('.p-sel');if(c&&!c.disabled&&marcados[li.dataset.cmd])c.checked=true;});
      }
      contar();
    }).catch(mal);
  }
  function elegidos(){
    return [].filter.call(shProps.querySelectorAll('li'),function(li){var c=li.querySelector('.p-sel');return c&&c.checked&&!c.disabled;});
  }
  function contar(){
    var l=elegidos();
    if(armadoEj&&!l.some(function(li){return li.dataset.riesgo==='1';}))armarEj(false);
    pEj.disabled=!l.length||cola.length>0;
    pEj.textContent=armadoEj?pEj.dataset.riesgo:pEj.dataset.plantilla.replace('{n}',l.length);
  }
  function armarEj(si){armadoEj=si;if(si)tArmado=Date.now();pEj.classList.toggle('armado',si);clearTimeout(tArm);}
  function armarCer(si){bCer.classList.toggle('armado',si);bCer.textContent=si?bCer.dataset.confirmar:bCer.dataset.normal;}
  function colaFin(clave,motivo){
    colaId++;cola=[];pCan.hidden=true;
    pEst.textContent=(pEst.dataset[clave]||'').replace('{motivo}',function(){return motivo||'';});
    shPestana();contar();propsCargar();
  }
  function colaPaso(id,intentos){
    if(id!==colaId)return;
    if(!cola.length){colaFin('fin');return;}
    var ag=colaAg,cmd=cola[0];
    pEst.textContent=pEst.dataset.progreso.replace('{n}',colaN-cola.length+1).replace('{m}',colaN);
    shPestana();
    shPeticion({shell:ag,op:'ejecutar',texto:cmd}).then(function(r){
      if(id!==colaId)return;
      if(r.ok){
        cola.shift();delete marcados[cmd];propsCargar();
        if(!cola.length){colaFin('fin');return;}
        setTimeout(function(){esperarLibre(id,0);},800);return;
      }
      if(r.status!==409){colaFin('error',r.msg);return;}
      // 409: terminal ocupada (se espera) o comando que ya no esta propuesto (tras tres intentos con la terminal libre, se detiene).
      pEst.textContent=pEst.dataset.esperando;
      fetch('shell/'+encodeURIComponent(ag),{cache:'no-store'}).then(function(x){
        if(id!==colaId)return;
        var abierta=x.headers.get('X-Shell')==='1',libre=x.headers.get('X-Shell-Libre')==='1',n=(intentos||0)+(libre?1:0);
        if(!abierta||n>=3){colaFin('error',r.msg);return;}
        setTimeout(function(){colaPaso(id,n);},1000);
      }).catch(function(){colaFin('error',r.msg);});
    },function(){if(id===colaId){colaFin('error','');mal();}});
  }
  function esperarLibre(id,n){
    if(id!==colaId)return;
    pEst.textContent=pEst.dataset.esperando;
    fetch('shell/'+encodeURIComponent(colaAg),{cache:'no-store'}).then(function(r){
      if(id!==colaId)return;
      if(r.headers.get('X-Shell')!=='1'){colaFin('error',shCerr.firstElementChild.textContent);return;}
      var libre=r.headers.get('X-Shell-Libre')==='1';
      if(libre&&n+1>=2){colaPaso(id,0);return;}
      setTimeout(function(){esperarLibre(id,libre?n+1:0);},400);
    }).catch(function(){colaFin('error','');mal();});
  }
  bTerm.addEventListener('click',function(ev){
    if(shAbierto){shOrigen=ev.currentTarget;shMostrar(false,{usuario:true});}else shAbrir(ev.currentTarget);
  });
  pest.addEventListener('click',function(ev){shAbrir(ev.currentTarget);});
  plegar.addEventListener('click',function(){shMostrar(false,{usuario:true});});
  shSec.addEventListener('keydown',function(ev){
    if(ev.key!=='Escape'||ev.defaultPrevented||document.querySelector('dialog[open]'))return;
    ev.preventDefault();shMostrar(false,{usuario:true});
  });
  bEj.addEventListener('click',function(ev){
    shOrigen=ev.currentTarget;
    (shAbierto?Promise.resolve():shAbrir(bEj)).then(propsCargar).then(function(){
      var c=shProps.querySelector('.p-sel:not(:disabled)');
      (c||$('sh-t')).focus({preventScroll:true});
    });
  });
  function separador(el,o){
    function fin(){
      if(!o.act())return;
      o.act(false);document.body.classList.remove('arrastrando');o.aplicar(o.actual(),true);
    }
    el.addEventListener('pointerdown',function(ev){
      if(ev.button)return;
      o.act(true);el.setPointerCapture(ev.pointerId);document.body.classList.add('arrastrando');ev.preventDefault();
    });
    el.addEventListener('pointermove',function(ev){if(o.act())o.aplicar(o.desde(ev));});
    el.addEventListener('pointerup',fin);
    el.addEventListener('pointercancel',fin);
    el.addEventListener('keydown',function(ev){
      var paso=ev.shiftKey?96:24,n=null,a=o.actual();
      if(ev.key==='ArrowLeft')n=a-o.signo*paso;
      else if(ev.key==='ArrowRight')n=a+o.signo*paso;
      else if(ev.key==='Home')n=0;
      else if(ev.key==='End')n=1e5;
      if(n===null)return;
      ev.preventDefault();o.aplicar(n,true);
    });
  }
  var arrLado=false,shLetra=tamLetra(shTerm,'torre.sh.letra');
  separador(sep,{signo:-1,act:function(v){if(v===undefined)return arrastrando;arrastrando=v;},
    actual:function(){return anchoAct;},aplicar:aplicarAncho,
    desde:function(ev){return innerWidth-ev.clientX;}});
  separador($('lado-sep'),{signo:1,act:function(v){if(v===undefined)return arrLado;arrLado=v;},
    actual:function(){return ladoAct;},aplicar:aplicarLado,
    desde:function(ev){return ev.clientX;}});
  $('sh-menor').addEventListener('click',function(){shLetra(-1);});
  $('sh-mayor').addEventListener('click',function(){shLetra(1);});
  window.addEventListener('resize',function(){aplicarLado(ladoAncho);aplicarAncho(ancho);});
  mq.addEventListener('change',shModal);
  $('sh-abrir').addEventListener('click',function(){shOp('abrir').then(function(){shTick();});});
  shProps.addEventListener('change',function(ev){
    var c=ev.target.closest('.p-sel');if(!c)return;
    var li=c.closest('li');
    if(c.checked)marcados[li.dataset.cmd]=true;else delete marcados[li.dataset.cmd];
    armarEj(false);contar();
  });
  shProps.addEventListener('click',function(ev){
    var b=ev.target.closest('.p-copiar');if(!b)return;
    shInput.value=b.closest('li').dataset.cmd;shInput.focus();
  });
  $('p-todos').addEventListener('click',function(){
    [].forEach.call(shProps.querySelectorAll('li'),function(li){
      var c=li.querySelector('.p-sel');
      if(c&&!c.disabled&&li.dataset.ejec==='1'&&li.dataset.riesgo==='0'){c.checked=true;marcados[li.dataset.cmd]=true;}
    });
    armarEj(false);contar();
  });
  pEj.addEventListener('click',function(){
    var l=elegidos();if(!l.length||cola.length)return;
    if(l.some(function(li){return li.dataset.riesgo==='1';})&&!armadoEj){
      // Primer clic: el botón pasa a rojo y pide un segundo clic en 10 s; antes solo cambiaba
      // el texto y pasaba desapercibido («no ejecuta nada»).
      armarEj(true);tArm=setTimeout(function(){armarEj(false);contar();},10000);contar();return;
    }
    if(armadoEj&&Date.now()-tArmado<500)return;
    armarEj(false);
    cola=l.map(function(li){return li.dataset.cmd;});colaAg=sel;colaN=cola.length;pCan.hidden=false;pEj.disabled=true;
    if(!shAbierto)shMostrar(true,{usuario:true});
    colaPaso(++colaId,0);
  });
  pCan.addEventListener('click',function(){colaFin('cancelada');});
  shForm.addEventListener('submit',function(ev){
    ev.preventDefault();var v=shInput.value;if(!sel||!v.trim())return;
    shOp('texto',{texto:v}).then(function(r){if(r.ok){shInput.value='';setTimeout(shTick,200);}});
  });
  shForm.addEventListener('click',function(ev){
    var b=ev.target.closest('[data-sh-tecla]');if(!b||!sel)return;
    shOp('tecla',{tecla:b.dataset.shTecla}).then(function(){setTimeout(shTick,200);});
  });
  bCer.addEventListener('click',function(){
    clearTimeout(tCer);
    if(!bCer.classList.contains('armado')){armarCer(true);tCer=setTimeout(function(){armarCer(false);},5000);return;}
    armarCer(false);
    shOp('cerrar').then(function(){shTick();});
  });

  // Arranque: va al final porque elegir() llama a shReset(), que usa las variables
  // de la terminal declaradas arriba; antes de asignarlas valen undefined y el script se cae.
  letra(0);shLetra(0);aplicar();aplicarLado(ladoAncho);aplicarAncho(ancho);
  var inicial=decodeURIComponent(location.hash.slice(1)),v0=visibles();
  if(items().some(function(b){return b.dataset.p===inicial;}))elegir(inicial);
  else if(v0.length)elegir(v0[0].dataset.p);
  // Cambiar solo el #agente (un aviso de escritorio, un enlace, la barra de direcciones)
  // no recarga la página: se cambia de agente aquí.
  window.addEventListener('hashchange',function(){
    var p=decodeURIComponent(location.hash.slice(1));
    if(items().some(function(b){return b.dataset.p===p;}))elegir(p);
  });
  // ── Archivos: resaltado de código. Pura (se prueba con Node): sin DOM ni estado.
  function resaltar(texto,leng){
    var esc=function(s){return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');};
    var C='break case catch class const continue default do else enum extends false final finally for if import in '+
      'instanceof interface new null private protected public return static super switch this throw true try void while';
    var L={
      python:{h:1,tq:1,k:'and as assert async await break class continue def del elif else except False finally for from global '+
        'if import in is lambda None nonlocal not or pass raise return self True try while with yield match case'},
      javascript:{b:1,bt:1,k:'async await break case catch class const continue debugger default delete do else export extends '+
        'false finally for from function if import in instanceof let new null of return static super switch this throw true try '+
        'typeof undefined var void while with yield'},
      php:{b:1,h:1,k:'abstract array as break case catch class const continue default do echo else elseif extends false final '+
        'finally fn for foreach function if implements include interface namespace new null private protected public require '+
        'return static switch throw trait true try use while yield'},
      shell:{h:1,bt:1,k:'if then else elif fi for in do done while until case esac function return export local readonly echo exit set unset'},
      ruby:{h:1,k:'begin class def do else elsif end ensure false for if in module next nil rescue return self super then true unless until when while yield'},
      go:{b:1,bt:1,k:'break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package range return select struct switch true type var'},
      rust:{b:1,k:'as async await break const continue crate else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while None Some Ok Err'},
      sql:{sq:1,i:1,k:'select from where insert into update delete create table alter drop join left right inner outer on group by order '+
        'having limit offset and or not null as values set primary key foreign references index distinct union all case when then else end is in like between'},
      css:{bl:1,k:''},
      html:{x:1,k:''},
      yaml:{h:1,k:'true false null yes no'},
      toml:{h:1,k:'true false'},
      json:{k:'true false null'},
      markdown:{k:''}
    };
    ['typescript','java','kotlin','swift','c','cpp','csharp','dart'].forEach(function(n){
      L[n]={b:1,bt:n==='typescript'||n==='kotlin'||n==='dart',k:C+(n==='typescript'?' let function type readonly implements as any number string boolean of async await export from':'')+
        (n==='kotlin'?' fun val var when object is':'')+(n==='swift'?' func let var guard struct protocol self nil':'')+
        (n==='c'||n==='cpp'?' int char float double long short unsigned signed struct typedef sizeof auto nullptr namespace using template':'')+
        (n==='csharp'?' using namespace var string int bool async await':'')+(n==='dart'?' var dynamic late required async await':'')};
    });
    var d=L[leng];
    if(!d)return esc(texto);
    var p=[];
    if(d.tq)p.push('"{3}[\\\\s\\\\S]*?(?:"{3}|$)',"'{3}[\\\\s\\\\S]*?(?:'{3}|$)");
    if(d.x)p.push('<!--[\\\\s\\\\S]*?(?:-->|$)');
    if(d.b||d.bl||d.sq)p.push('/\\\\*[\\\\s\\\\S]*?(?:\\\\*/|$)');
    if(d.b)p.push('//[^\\\\n]*');
    if(d.h)p.push('#[^\\\\n]*');
    if(d.sq)p.push('--[^\\\\n]*');
    var nc=p.length;
    p.push('"(?:[^"\\\\\\\\\\\\n]|\\\\\\\\.)*"?',"'(?:[^'\\\\\\\\\\\\n]|\\\\\\\\.)*'?");
    if(d.bt)p.push('`(?:[^`\\\\\\\\]|\\\\\\\\.)*`?');
    var ns=p.length;
    p.push('\\\\b\\\\d+(?:\\\\.\\\\d+)?\\\\b','[A-Za-z_$][\\\\w$]*');
    var re=new RegExp(p.map(function(x){return '('+x+')';}).join('|'),'g'),
        kw={},m,o='',u=0;
    d.k.split(' ').forEach(function(w){if(w)kw[d.i?w.toLowerCase():w]=1;});
    while((m=re.exec(texto))){
      var g=1;while(m[g]===undefined)g++;
      var t=m[0],cl='';
      if(g<=nc)cl='c';else if(g<=ns)cl='s';else if(g===ns+1)cl='n';
      else if(kw[d.i?t.toLowerCase():t])cl='k';
      o+=esc(texto.slice(u,m.index))+(cl?'<span class="'+cl+'">'+esc(t)+'</span>':esc(t));
      u=re.lastIndex;
      if(!t.length)re.lastIndex++;
    }
    return o+esc(texto.slice(u));
  }
  // ── Archivos: árbol del worktree del agente, visor y editor. Se habla con /api/archivos
  // (con el token del panel); el servidor solo deja salir de la carpeta del agente.
  var arSec=$('archivos'),arPest=$('ar-pestana'),arArbol=$('ar-arbol'),arEst=$('ar-estado'),arAbierto=false,arAg=null,
      visor=$('visor'),viCuerpo=$('vi-cuerpo'),viG=$('vi-guardar'),viR=$('vi-recargar'),viC=$('vi-cerrar'),viE=$('vi-error'),
      viEst=$('vi-estado'),viLeng=$('vi-leng'),viRuta=null,viMtime='',viOriginal='',viTexto=null,viRes=null,viLengAct='',
      viBlob=null,viArmado=false,viTArm=null,viOrigen=null,viPintar=0;
  function arPedir(d){
    d.agente=arAg||sel;
    return fetch('/api/archivos',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(d)})
      .then(function(r){
        var json=(r.headers.get('Content-Type')||'').indexOf('json')>=0;
        if(r.status===403&&!json){location.reload();throw 0;}
        return r;
      });
  }
  function arJson(d){
    return arPedir(d).then(function(r){
      return r.json().catch(function(){return {};}).then(function(j){
        if(!r.ok)throw (j&&j.mensaje)||visor.dataset.error;
        return j;
      });
    });
  }
  function arFicha(){
    var f=ficha.firstElementChild,wt=f?(f.dataset.wt||''):'';
    $('ar-raiz').textContent=wt;
    if(!wt){if(arAbierto)arMostrar(false);return;}
    if(arAbierto&&arAg!==sel)arRaiz();
  }
  function arMostrar(si,o){
    o=o||{};arAbierto=si;arSec.hidden=!si;arPest.hidden=si;
    [arPest,$('ar-plegar')].forEach(function(x){x.setAttribute('aria-expanded',si?'true':'false');});
    if(si){
      if(shAbierto)shMostrar(false,{usuario:true});
      if(cbAbierto)cbMostrar(false);
      if(prAbierto)prMostrar(false);
      if(pbAbierto)pbMostrar(false);
      if(taAbierto)taMostrar(false);
      arRaiz();
      if(o.foco)$('ar-t').focus({preventScroll:true});
    }else if(o.foco)arPest.focus({preventScroll:true});
  }
  function arAbiertas(){
    return Array.prototype.map.call(arArbol.querySelectorAll('[aria-expanded=true]'),function(li){return li.dataset.ruta;});
  }
  function arRaiz(){
    var antes=arAg===sel?arAbiertas():[];
    arAg=sel;arEst.textContent=visor.dataset.cargando;
    return arCargar(arArbol,'').then(function(){
      arEst.textContent=arArbol.children.length?arEst.textContent:visor.dataset.vacia;
      return antes.reduce(function(pr,ruta){
        return pr.then(function(){
          var li=arArbol.querySelector('[data-ruta="'+CSS.escape(ruta)+'"]');
          return li&&li.getAttribute('aria-expanded')==='false'?arAlternar(li):null;
        });
      },Promise.resolve());
    }).then(function(){arRoving();});
  }
  function arCargar(ul,ruta){
    return arJson({op:'listar',ruta:ruta}).then(function(d){
      ul.textContent='';
      d.entradas.forEach(function(e){
        var li=document.createElement('li'),sp=document.createElement('span');
        li.setAttribute('role','treeitem');li.tabIndex=-1;li.dataset.ruta=ruta?ruta+'/'+e.n:e.n;
        li.setAttribute('aria-selected','false');
        if(e.dir)li.setAttribute('aria-expanded','false');
        if(e.oculto)li.className='oculto';
        sp.textContent=e.n;li.appendChild(sp);ul.appendChild(li);
      });
      if(ul===arArbol)arEst.textContent=d.recortada?visor.dataset.recortada:'';
    }).catch(function(m){arEst.textContent=typeof m==='string'?m:visor.dataset.error;});
  }
  function arAlternar(li){
    if(li.getAttribute('aria-expanded')==='true'){
      li.setAttribute('aria-expanded','false');var g=li.querySelector('ul');if(g)g.remove();
      return Promise.resolve();
    }
    var ul=document.createElement('ul');ul.setAttribute('role','group');
    li.setAttribute('aria-expanded','true');li.appendChild(ul);
    return arCargar(ul,li.dataset.ruta);
  }
  function arVisibles(){
    return Array.prototype.filter.call(arArbol.querySelectorAll('[role=treeitem]'),function(li){return li.offsetParent!==null;});
  }
  function arRoving(li){
    var todos=arArbol.querySelectorAll('[role=treeitem]');
    li=li||arArbol.querySelector('[aria-selected=true]')||todos[0];
    Array.prototype.forEach.call(todos,function(x){x.tabIndex=x===li?0:-1;x.setAttribute('aria-selected',x===li?'true':'false');});
    return li;
  }
  function arElegir(li){if(li){arRoving(li);li.focus({preventScroll:false});}}
  arPest.addEventListener('click',function(){arMostrar(true,{foco:true});});
  $('ar-plegar').addEventListener('click',function(){arMostrar(false,{foco:true});});
  $('ar-actualizar').addEventListener('click',function(){arRaiz();});
  arArbol.addEventListener('click',function(ev){
    var li=ev.target.closest('[role=treeitem]');if(!li)return;
    arElegir(li);
    if(li.hasAttribute('aria-expanded'))arAlternar(li);
  });
  arArbol.addEventListener('dblclick',function(ev){
    var li=ev.target.closest('[role=treeitem]');
    if(li&&!li.hasAttribute('aria-expanded'))viAbrir(li.dataset.ruta,li);
  });
  arArbol.addEventListener('keydown',function(ev){
    var li=ev.target.closest('[role=treeitem]');if(!li)return;
    var v=arVisibles(),i=v.indexOf(li),dir=li.hasAttribute('aria-expanded'),ab=li.getAttribute('aria-expanded')==='true';
    if(ev.key==='ArrowDown')arElegir(v[i+1]);
    else if(ev.key==='ArrowUp')arElegir(v[i-1]);
    else if(ev.key==='Home')arElegir(v[0]);
    else if(ev.key==='End')arElegir(v[v.length-1]);
    else if(ev.key==='ArrowRight'){if(dir&&!ab)arAlternar(li);else if(ab)arElegir(li.querySelector('[role=treeitem]'));}
    else if(ev.key==='ArrowLeft'){if(ab)arAlternar(li);else arElegir(li.parentElement.closest('[role=treeitem]'));}
    else if(ev.key==='Enter'||ev.key===' '){if(dir)arAlternar(li);else viAbrir(li.dataset.ruta,li);}
    else return;
    ev.preventDefault();
  });
  arSec.addEventListener('keydown',function(ev){
    if(ev.key!=='Escape'||ev.defaultPrevented||document.querySelector('dialog[open]'))return;
    ev.preventDefault();arMostrar(false,{foco:true});
  });
  // ── Cambios: commits y diff del agente frente a la rama base. Solo lectura, por /api/cambios
  // (con el token del panel); el servidor solo mira dentro del worktree del agente.
  var cbSec=$('cambios'),cbPest=$('cb-pestana'),cbLista=$('cb-lista'),cbDiff=$('cb-diff'),cbEst=$('cb-estado'),
      cbAbierto=false,cbAg=null,cbRuta=null;
  function pintarDiff(texto){
    var esc=function(x){return x.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');};
    return String(texto||'').split('\\n').map(function(l){
      var c=l.indexOf('@@')===0?'cb-hunk':/^(diff |index |--- |\\+\\+\\+ |new file|deleted file|similarity|rename )/.test(l)?'cb-meta':
        l.charAt(0)==='+'?'cb-mas':l.charAt(0)==='-'?'cb-menos':'';
      return c?'<span class="'+c+'">'+esc(l)+'</span>':esc(l);
    }).join('\\n');
  }
  function cbPedir(d){
    d.agente=cbAg||sel;
    return fetch('/api/cambios',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(d)})
      .then(function(r){
        var json=(r.headers.get('Content-Type')||'').indexOf('json')>=0;
        if(r.status===403&&!json){location.reload();throw 0;}
        return r.json().catch(function(){return {};}).then(function(j){if(!r.ok)throw (j&&j.mensaje)||cbSec.dataset.error;return j;});
      });
  }
  function cbMostrar(si,o){
    o=o||{};cbAbierto=si;cbSec.hidden=!si;cbPest.hidden=si;
    [cbPest,$('cb-plegar')].forEach(function(x){x.setAttribute('aria-expanded',si?'true':'false');});
    if(si){
      if(shAbierto)shMostrar(false,{usuario:true});
      if(arAbierto)arMostrar(false);
      if(prAbierto)prMostrar(false);
      if(pbAbierto)pbMostrar(false);
      if(taAbierto)taMostrar(false);
      cbCargar();
      if(o.foco)$('cb-t').focus({preventScroll:true});
    }else if(o.foco)cbPest.focus({preventScroll:true});
  }
  function cbFicha(){
    var f=ficha.firstElementChild,wt=f?(f.dataset.wt||''):'';
    if(!wt){if(cbAbierto)cbMostrar(false);return;}
    if(cbAbierto&&cbAg!==sel){cbRuta=null;cbCargar();}
  }
  function cbFila(a){
    var li=document.createElement('li'),b=document.createElement('button'),est=document.createElement('span'),
        n=document.createElement('span'),cu=document.createElement('span');
    b.type='button';b.className='cb-arch';b.dataset.ruta=a.ruta;b.title=a.ruta;
    est.className='cb-est cb-'+a.estado;est.textContent=a.estado;
    n.className='cb-nombre';n.textContent=a.ruta;
    cu.className='cb-cuenta';
    if(a.binario)cu.textContent='bin';
    else{
      var m=document.createElement('span'),r=document.createElement('span');
      m.className='cb-mas';m.textContent='+'+a.mas;r.className='cb-menos';r.textContent='\\u2212'+a.menos;
      cu.appendChild(m);cu.appendChild(document.createTextNode(' '));cu.appendChild(r);
    }
    b.appendChild(est);b.appendChild(n);
    if(a.pendiente){var p=document.createElement('span');p.className='cb-pend';p.textContent=cbSec.dataset.pendiente;b.appendChild(p);}
    b.appendChild(cu);
    b.setAttribute('aria-current',a.ruta===cbRuta?'true':'false');
    li.appendChild(b);return li;
  }
  function cbCargar(){
    cbAg=sel;cbEst.textContent=cbSec.dataset.cargando;
    return cbPedir({op:'resumen'}).then(function(d){
      $('cb-info').textContent=(d.rama||'')+(d.base?' \\u00b7 '+cbSec.dataset.base.replace('{base}',function(){return d.base;}):'');
      var c=$('cb-commits'),tit=document.createElement('p');c.textContent='';
      tit.className='tenue';
      tit.textContent=d.commits.length?cbSec.dataset.commits.replace('{n}',d.commits.length):cbSec.dataset.sincommits;
      c.appendChild(tit);
      if(d.commits.length){
        var ul=document.createElement('ul');
        d.commits.forEach(function(k){
          var li=document.createElement('li'),h=document.createElement('code');
          h.textContent=k.h;li.appendChild(h);li.appendChild(document.createTextNode(k.s));li.title=k.s;ul.appendChild(li);
        });
        c.appendChild(ul);
      }
      cbLista.textContent='';
      d.archivos.forEach(function(a){cbLista.appendChild(cbFila(a));});
      cbEst.textContent=d.archivos.length?(d.recortado?cbSec.dataset.recortado:''):cbSec.dataset.sincambios;
      if(cbRuta&&d.archivos.some(function(a){return a.ruta===cbRuta;}))cbVer(cbRuta);
      else{cbRuta=null;cbDiff.hidden=true;cbDiff.textContent='';}
    }).catch(function(m){cbEst.textContent=typeof m==='string'?m:cbSec.dataset.error;});
  }
  function cbVer(ruta){
    cbRuta=ruta;
    Array.prototype.forEach.call(cbLista.querySelectorAll('.cb-arch'),function(b){b.setAttribute('aria-current',b.dataset.ruta===ruta?'true':'false');});
    cbDiff.hidden=false;cbDiff.textContent=cbSec.dataset.cargando;
    return cbPedir({op:'diff',ruta:ruta}).then(function(d){
      if(cbRuta!==ruta)return;
      if(d.binario){cbDiff.textContent=cbSec.dataset.binario;return;}
      cbDiff.innerHTML=pintarDiff(d.texto);
      if(d.recortado){var aviso=document.createElement('span');aviso.className='cb-meta';aviso.textContent='\\n'+cbSec.dataset.recortado;cbDiff.appendChild(aviso);}
    }).catch(function(m){if(cbRuta===ruta)cbDiff.textContent=typeof m==='string'?m:cbSec.dataset.error;});
  }
  cbPest.addEventListener('click',function(){cbMostrar(true,{foco:true});});
  $('cb-plegar').addEventListener('click',function(){cbMostrar(false,{foco:true});});
  $('cb-actualizar').addEventListener('click',function(){cbCargar();});
  cbLista.addEventListener('click',function(ev){var b=ev.target.closest('.cb-arch');if(b)cbVer(b.dataset.ruta);});
  cbSec.addEventListener('keydown',function(ev){
    if(ev.key!=='Escape'||ev.defaultPrevented||document.querySelector('dialog[open]'))return;
    ev.preventDefault();cbMostrar(false,{foco:true});
  });
  // ── PR y CI: el pull request de la rama del agente, sus checks y comentarios (/api/pr, solo
  // lectura). «Pasar al agente» le manda las últimas líneas del log de un check fallido.
  var prSec=$('pr'),prPest=$('pr-pestana'),prEst=$('pr-estado'),prT=JSON.parse(prSec.dataset.textos),
      prAbierto=false,prAg=null,prNum=null,prDe=null,prRepo=null,prTodos=false;
  try{prTodos=localStorage.getItem('torre.pr.todos')==='1';}catch(e){}
  function mensajeFallo(plantilla,check,log){
    var fijo=String(plantilla).replace('{check}',function(){return check;}),sitio=7000-(fijo.length-5);
    var l=String(log||'');if(l.length>sitio)l=l.slice(l.length-sitio);
    return fijo.replace('{log}',function(){return l;});
  }
  function prPedir(d){
    d.agente=prAg||sel;
    return fetch('/api/pr',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(d)})
      .then(function(r){
        var json=(r.headers.get('Content-Type')||'').indexOf('json')>=0;
        if(r.status===403&&!json){location.reload();throw 0;}
        return r.json().catch(function(){return {};}).then(function(j){if(!r.ok)throw (j&&j.mensaje)||prSec.dataset.error;return j;});
      });
  }
  function prMostrar(si,o){
    o=o||{};prAbierto=si;prSec.hidden=!si;prPest.hidden=si;
    [prPest,$('pr-plegar')].forEach(function(x){x.setAttribute('aria-expanded',si?'true':'false');});
    if(si){
      if(shAbierto)shMostrar(false,{usuario:true});
      if(arAbierto)arMostrar(false);
      if(cbAbierto)cbMostrar(false);
      if(pbAbierto)pbMostrar(false);
      if(taAbierto)taMostrar(false);
      prCargar();
      if(o.foco)$('pr-t').focus({preventScroll:true});
    }else if(o.foco)prPest.focus({preventScroll:true});
  }
  function prFicha(){
    var f=ficha.firstElementChild,wt=f?(f.dataset.wt||''):'';
    if(!wt){if(prAbierto)prMostrar(false);return;}
    if(prAbierto&&prDe!==sel)prCargar();
  }
  function prNodo(padre,etiqueta,texto,clase){
    var n=document.createElement(etiqueta);if(clase)n.className=clase;if(texto!=null)n.textContent=texto;padre.appendChild(n);return n;
  }
  var PR_ICONO={ok:'✓',fallo:'✗',curso:'●',cancelado:'⊘',omitido:'–',neutro:'–'};
  // Lista de PR abiertos del repositorio, primero los que piden atención; el elegido (prNum) se ve
  // abajo. Sin elegir, el de la rama del agente, o el primero de la lista si ese ya no está abierto.
  // Con «Todos los proyectos», la lista llega agrupada por repositorio y cada PR dice por qué
  // agente se atiende (dataset.agente): el detalle y sus botones van por ese agente.
  function prVista(){
    $('pr-ver-este').setAttribute('aria-pressed',prTodos?'false':'true');
    $('pr-ver-todos').setAttribute('aria-pressed',prTodos?'true':'false');
  }
  function prLista(datos,actual){
    var cont=$('pr-lista');cont.textContent='';
    if(!datos)return;
    // En «Todos los proyectos» se omiten los repositorios sin PR abiertos; los que fallan, no.
    var grupos=prTodos?datos.filter(function(g){return g.mensaje||g.prs.length;}):[{prs:datos}],total=0;
    grupos.forEach(function(g){total+=(g.prs||[]).length;});
    prNodo(cont,'h4',prT.pr_abiertos.replace('{n}',function(){return String(total);}));
    if(!total)prNodo(cont,'p',prT.pr_sin_abiertos,'tenue');
    grupos.forEach(function(g){
      if(prTodos){
        prNodo(cont,'p',g.repo,'pr-repo');
        if(g.mensaje){prNodo(cont,'p',g.mensaje,'tenue');return;}
      }
      if(!g.prs.length)return;
      prItems(prNodo(cont,'ul'),g.prs,actual,g.repo);
    });
  }
  function prItems(ul,prs,actual,repo){
    prs.forEach(function(x){
      var b=prNodo(prNodo(ul,'li'),'button',null,'pr-item');b.type='button';b.dataset.numero=x.numero;
      if(x.agente){b.dataset.agente=x.agente;b.dataset.repo=repo;}
      var est=x.checks.fallo?'fallo':x.checks.curso?'curso':x.checks.ok?'ok':'neutro';
      var ico=prNodo(b,'span',PR_ICONO[est],'pr-ch-ico ch-'+est);ico.title=prT['ch_'+est]||est;
      prNodo(b,'span','#'+x.numero+' '+x.titulo,'pr-it-tit');
      if(x.atencion)prNodo(b,'span',prT.pr_atencion,'pr-et pr-conf');
      if(x.conflictos)prNodo(b,'span',prT.pr_conflictos,'pr-et pr-conf');
      if(x.revision==='CHANGES_REQUESTED')prNodo(b,'span',prT.pr_revision_CHANGES_REQUESTED,'pr-et pr-rev-CHANGES_REQUESTED');
      if(x.borrador)prNodo(b,'span',prT.pr_borrador,'pr-et');
      if(x.propio)prNodo(b,'span',prT.pr_propio,'pr-et');
      b.title=x.rama;
      if(actual&&x.numero===actual&&(!prTodos||repo===prRepo||(!prRepo&&x.agente===prAg)))b.setAttribute('aria-current','true');
    });
  }
  function prCargar(){
    if(prDe!==sel){prNum=null;prAg=sel;prRepo=null;}
    prDe=sel;prVista();prEst.textContent=prSec.dataset.cargando;
    var cab=$('pr-cab'),chk=$('pr-checks'),com=$('pr-coment');
    var lista=prTodos?prPedir({op:'todos'}).then(function(d){return d.repos;},function(){return null;})
                     :prPedir({op:'lista'}).then(function(d){return d.prs;},function(){return null;});
    return Promise.all([lista,prPedir({op:'estado',numero:prNum})]).then(function(res){
      var prs=res[0],d=res[1];
      if(prNum===null&&prs&&prs.length&&(!d.pr||d.pr.estado!=='OPEN')){
        var todos=[];
        (prTodos?prs:[{prs:prs}]).forEach(function(g){(g.prs||[]).forEach(function(x){todos.push({x:x,repo:g.repo});});});
        var p0=todos.filter(function(t){return t.x.atencion;})[0]||todos[0];
        if(p0){prNum=p0.x.numero;if(p0.x.agente){prAg=p0.x.agente;prRepo=p0.repo;}return prCargar();}
      }
      prLista(prs,d.pr?d.pr.numero:null);
      cab.textContent='';chk.textContent='';com.textContent='';
      var p=d.pr;
      if(!p){prEst.textContent=prT.pr_sin_pr;return;}
      prEst.textContent='';
      var a=prNodo(cab,'a','#'+p.numero+' '+p.titulo,'pr-enlace');
      a.href=p.url;a.target='_blank';a.rel='noopener noreferrer';a.title=prT.pr_abrir;
      var et=prNodo(cab,'p',null,'pr-etiquetas');
      prNodo(et,'span',prT['pr_estado_'+p.estado]||p.estado,'pr-et pr-'+p.estado);
      if(p.borrador)prNodo(et,'span',prT.pr_borrador,'pr-et');
      if(prT['pr_revision_'+p.revision])prNodo(et,'span',prT['pr_revision_'+p.revision],'pr-et pr-rev-'+p.revision);
      if(p.conflictos)prNodo(et,'span',prT.pr_conflictos,'pr-et pr-conf');
      prNodo(et,'span',p.rama+' → '+p.base,'tenue');
      // «Integrar PR»: solo la persona, con un segundo clic; borrador o conflictos lo desactivan.
      if(p.estado==='OPEN'){
        var ac=prNodo(cab,'p',null,'pr-acciones');
        var bi=prNodo(ac,'button',prT.pr_integrar,'pr-integrar b peligro');bi.type='button';
        bi.dataset.numero=p.numero;bi.dataset.base=p.base;bi.disabled=!!(p.borrador||p.conflictos);
        bi.title=p.borrador?prT.pr_es_borrador:p.conflictos?prT.pr_con_conflictos:
          prT.pr_integrar_ayuda.replace('{base}',function(){return p.base;});
        // Con conflictos, el agente los resuelve: el panel solo le manda la instrucción.
        if(p.estado==='OPEN'&&p.conflictos){
          var br=prNodo(ac,'button',prT.pr_resolver,'pr-resolver b');br.type='button';br.title=prT.pr_resolver_ayuda;
          br.dataset.numero=p.numero;br.dataset.rama=p.rama;br.dataset.base=p.base;
        }
      }
      prNodo(chk,'h4',prT.pr_checks);
      if(!p.checks.length)prNodo(chk,'p',prT.pr_sin_checks,'tenue');
      else{
        var ul=prNodo(chk,'ul');
        p.checks.forEach(function(c){
          var li=prNodo(ul,'li');
          var ico=prNodo(li,'span',PR_ICONO[c.estado]||'–','pr-ch-ico ch-'+c.estado);ico.title=prT['ch_'+c.estado]||c.estado;
          var n=prNodo(li,c.url?'a':'span',c.nombre,'pr-ch-nombre');
          if(c.url){n.href=c.url;n.target='_blank';n.rel='noopener noreferrer';}
          n.title=(c.flujo?c.flujo+' · ':'')+(prT['ch_'+c.estado]||c.estado);
          if(c.log){var b=prNodo(li,'button',prT.pr_pasar,'b pr-pasar');b.type='button';b.dataset.url=c.url;b.dataset.nombre=c.nombre;}
        });
      }
      prNodo(com,'h4',prT.pr_comentarios);
      if(!p.comentarios.length)prNodo(com,'p',prT.pr_sin_comentarios,'tenue');
      p.comentarios.forEach(function(c){
        var q=prNodo(com,'div',null,'pr-com');
        prNodo(q,'b',c.autor);
        if(prT['pr_revision_'+c.veredicto])prNodo(q,'span',prT['pr_revision_'+c.veredicto],'pr-rev-'+c.veredicto);
        if(c.cuerpo)prNodo(q,'span',c.cuerpo,'pr-txt');
      });
    }).catch(function(m){prEst.textContent=typeof m==='string'?m:prSec.dataset.error;});
  }
  prPest.addEventListener('click',function(){prMostrar(true,{foco:true});});
  $('pr-plegar').addEventListener('click',function(){prMostrar(false,{foco:true});});
  $('pr-actualizar').addEventListener('click',function(){prCargar();});
  [['pr-ver-este',false],['pr-ver-todos',true]].forEach(function(v){
    $(v[0]).addEventListener('click',function(){
      if(prTodos===v[1])return;
      prTodos=v[1];try{localStorage.setItem('torre.pr.todos',prTodos?'1':'0');}catch(e){}
      prNum=null;prAg=sel;prRepo=null;prCargar();
    });
  });
  $('pr-lista').addEventListener('click',function(ev){
    var b=ev.target.closest('.pr-item');if(!b)return;
    prNum=Number(b.dataset.numero);
    if(b.dataset.agente){prAg=b.dataset.agente;prRepo=b.dataset.repo;}
    prCargar();
  });
  $('pr-checks').addEventListener('click',function(ev){
    var b=ev.target.closest('.pr-pasar');if(!b)return;
    var antes=b.textContent;b.disabled=true;b.textContent=prT.pr_pasando;
    prPedir({op:'log',url:b.dataset.url}).then(function(d){
      return accion({proyecto:prAg||sel,texto:mensajeFallo(prT.pr_mensaje_fallo,b.dataset.nombre,d.log)});
    }).then(function(){prEst.textContent=prT.pr_enviado;})
      .catch(function(m){prEst.textContent=typeof m==='string'?m:prT.pr_sin_log;})
      .then(function(){b.disabled=false;b.textContent=antes;});
  });
  $('pr-cab').addEventListener('click',function(ev){
    var b=ev.target.closest('.pr-resolver');if(!b||b.disabled)return;
    var v={numero:b.dataset.numero,rama:b.dataset.rama,base:b.dataset.base},
        texto=prT.pr_mensaje_conflictos.replace(/[{](numero|rama|base)[}]/g,function(_,k){return v[k];});
    b.disabled=true;
    Promise.resolve(accion({proyecto:prAg||sel,texto:texto}))
      .then(function(){prEst.textContent=prT.pr_enviado;})
      .catch(function(m){prEst.textContent=typeof m==='string'?m:prSec.dataset.error;})
      .then(function(){b.disabled=false;});
  });
  var prArmT=null;
  $('pr-cab').addEventListener('click',function(ev){
    var b=ev.target.closest('.pr-integrar');if(!b||b.disabled)return;
    clearTimeout(prArmT);
    if(!b.classList.contains('armado')){
      b.classList.add('armado');b.textContent=prT.pr_integrar_confirmar.replace('{base}',function(){return b.dataset.base;});
      prArmT=setTimeout(function(){b.classList.remove('armado');b.textContent=prT.pr_integrar;},5000);return;
    }
    var n=Number(b.dataset.numero),ag=prAg||sel;
    b.classList.remove('armado');b.disabled=true;b.textContent=prT.pr_integrando;
    prPedir({op:'integrar',numero:n}).then(function(){
      // El agente se entera solo: el aviso sale sin otro clic. El botón queda solo para reintentar.
      var num=function(){return String(n);};
      function avisar(){return Promise.resolve(accion({proyecto:ag,texto:prT.pr_aviso_agente.replace('{numero}',num)}));}
      return Promise.all([avisar(),prCargar().catch(function(){})]).then(function(r){
        if(r[0]===true){prEst.textContent=prT.pr_integrado_avisado.replace('{numero}',num);return;}
        prEst.textContent=prT.pr_integrado_sin_aviso.replace('{numero}',num);
        var av=prNodo(prNodo($('pr-cab'),'p',null,'pr-acciones'),'button',prT.pr_avisar,'b pr-avisar');av.type='button';
        av.addEventListener('click',function(){
          av.disabled=true;
          avisar().then(function(ok){if(ok===true){prEst.textContent=prT.pr_enviado;av.remove();}else av.disabled=false;});
        });
      });
    }).catch(function(m){prEst.textContent=typeof m==='string'?m:prSec.dataset.error;b.disabled=false;b.textContent=prT.pr_integrar;});
  });
  prSec.addEventListener('keydown',function(ev){
    if(ev.key!=='Escape'||ev.defaultPrevented||document.querySelector('dialog[open]'))return;
    ev.preventDefault();prMostrar(false,{foco:true});
  });
  // Mientras está abierta se refresca cada minuto (los checks cambian solos).
  setInterval(function(){if(prAbierto&&!document.hidden)prCargar();},60000);
  // ── Pruebas: correr las pruebas del proyecto en el worktree del agente (/api/pruebas). Una
  // ejecución por agente, en segundo plano; mientras corre se consulta su estado.
  var pbSec=$('pruebas'),pbPest=$('pb-pestana'),pbT=JSON.parse(pbSec.dataset.textos),pbAbierto=false,pbAg=null,
      pbReloj=0,pbUltimo=null,pbIcono={ok:'✓',fallo:'✗',corriendo:'●',detenida:'⊘',interrumpida:'⊘',nada:''};
  function pbPedir(d){
    d.agente=pbAg||sel;
    return fetch('/api/pruebas',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(d)})
      .then(function(r){
        var json=(r.headers.get('Content-Type')||'').indexOf('json')>=0;
        if(r.status===403&&!json){location.reload();throw 0;}
        return r.json().catch(function(){return {};}).then(function(j){if(!r.ok)throw (j&&j.mensaje)||pbT.pb_error;return j;});
      });
  }
  function pbMostrar(si,o){
    o=o||{};pbAbierto=si;pbSec.hidden=!si;pbPest.hidden=si;
    [pbPest,$('pb-plegar')].forEach(function(x){x.setAttribute('aria-expanded',si?'true':'false');});
    if(si){
      if(shAbierto)shMostrar(false,{usuario:true});
      if(arAbierto)arMostrar(false);
      if(cbAbierto)cbMostrar(false);
      if(prAbierto)prMostrar(false);
      if(taAbierto)taMostrar(false);
      pbCargar(true);
      if(o.foco)$('pb-t').focus({preventScroll:true});
    }else{clearTimeout(pbReloj);if(o.foco)pbPest.focus({preventScroll:true});}
  }
  function pbFicha(){
    var f=ficha.firstElementChild,wt=f?(f.dataset.wt||''):'';
    if(!wt){if(pbAbierto)pbMostrar(false);return;}
    if(pbAbierto&&pbAg!==sel)pbCargar(true);
  }
  function pbPintar(d,conComando){
    pbUltimo=d;
    var c=$('pb-comando');
    if(conComando||!c.value)c.value=d.comando||'';
    c.placeholder=pbT.pb_sin_comando;
    var corr=d.estado==='corriendo',est=$('pb-est'),t=pbT['pb_estado_'+d.estado]||'';
    est.className='pb-est pb-'+d.estado;
    est.textContent=(pbIcono[d.estado]?pbIcono[d.estado]+' ':'')+t+
      (d.fin&&d.inicio?' · '+pbT.pb_duracion.replace('{s}',function(){return Math.max(0,Math.round(d.fin-d.inicio));}):'');
    var sal=$('pb-salida'),abajo=sal.scrollTop+sal.clientHeight>=sal.scrollHeight-8;
    sal.textContent=d.salida||'';if(abajo)sal.scrollTop=sal.scrollHeight;
    $('pb-correr').hidden=corr;$('pb-detener').hidden=!corr;$('pb-pasar').hidden=d.estado!=='fallo';
    clearTimeout(pbReloj);
    if(corr&&pbAbierto)pbReloj=setTimeout(function(){pbCargar(false);},1500);
  }
  function pbCargar(conComando){
    pbAg=sel;
    return pbPedir({op:'estado'}).then(function(d){$('pb-msg').textContent='';pbPintar(d,conComando);})
      .catch(function(m){$('pb-msg').textContent=typeof m==='string'?m:pbT.pb_error;});
  }
  pbPest.addEventListener('click',function(){pbMostrar(true,{foco:true});});
  $('pb-plegar').addEventListener('click',function(){pbMostrar(false,{foco:true});});
  $('pb-correr').addEventListener('click',function(){
    var cmd=$('pb-comando').value.trim();
    if(!cmd){$('pb-msg').textContent=pbT.pb_sin_comando;return;}
    $('pb-msg').textContent='';
    pbPedir({op:'correr',comando:cmd}).then(function(){return pbCargar(false);})
      .catch(function(m){$('pb-msg').textContent=typeof m==='string'?m:pbT.pb_error;});
  });
  $('pb-comando').addEventListener('keydown',function(ev){if(ev.key==='Enter'){ev.preventDefault();$('pb-correr').click();}});
  $('pb-detener').addEventListener('click',function(){pbPedir({op:'detener'}).then(function(){return pbCargar(false);});});
  $('pb-pasar').addEventListener('click',function(){
    if(!pbUltimo)return;
    accion({proyecto:sel,texto:mensajeFallo(pbT.pb_mensaje_fallo,pbUltimo.comando,pbUltimo.salida)})
      .then(function(){$('pb-msg').textContent=pbT.pb_enviado;});
  });
  pbSec.addEventListener('keydown',function(ev){
    if(ev.key!=='Escape'||ev.defaultPrevented||document.querySelector('dialog[open]'))return;
    if(ev.target&&ev.target.id==='pb-comando')return;
    ev.preventDefault();pbMostrar(false,{foco:true});
  });
  // ── Tarea: la ficha de la tarea del agente en su worktree (/api/tarea), solo lectura, con
  // sus criterios de aceptación como checklist. Un agente con instrucción libre muestra lo pedido.
  var taSec=$('tarea'),taPest=$('ta-pestana'),taT=JSON.parse(taSec.dataset.textos),taAbierto=false,taAg=null,taRuta='';
  function taPedir(d){
    d.agente=taAg||sel;
    return fetch('/api/tarea',{method:'POST',cache:'no-store',
      headers:{'Content-Type':'application/json','X-Panel-Token':token,'X-Idioma':lang},body:JSON.stringify(d)})
      .then(function(r){
        var json=(r.headers.get('Content-Type')||'').indexOf('json')>=0;
        if(r.status===403&&!json){location.reload();throw 0;}
        return r.json().catch(function(){return {};}).then(function(j){if(!r.ok)throw (j&&j.mensaje)||taT.ta_error;return j;});
      });
  }
  function taMostrar(si,o){
    o=o||{};taAbierto=si;taSec.hidden=!si;taPest.hidden=si;
    [taPest,$('ta-plegar')].forEach(function(x){x.setAttribute('aria-expanded',si?'true':'false');});
    if(si){
      if(shAbierto)shMostrar(false,{usuario:true});
      if(arAbierto)arMostrar(false);
      if(cbAbierto)cbMostrar(false);
      if(prAbierto)prMostrar(false);
      if(pbAbierto)pbMostrar(false);
      taCargar();
      if(o.foco)$('ta-t').focus({preventScroll:true});
    }else if(o.foco)taPest.focus({preventScroll:true});
  }
  function taFicha(){
    var f=ficha.firstElementChild,wt=f?(f.dataset.wt||''):'';
    if(!wt){if(taAbierto)taMostrar(false);return;}
    if(taAbierto&&taAg!==sel)taCargar();
  }
  function taEl(tag,cls,txt){var x=document.createElement(tag);if(cls)x.className=cls;if(txt!=null)x.textContent=txt;return x;}
  function taPintar(d){
    var cab=$('ta-cab'),cr=$('ta-criterios'),extra=$('ta-extra');
    cab.textContent='';cr.textContent='';extra.textContent='';taRuta='';$('ta-revisar').hidden=true;
    if(d.libre){
      cab.appendChild(taEl('p','ta-nombre',d.titulo||''));
      cab.appendChild(taEl('p','ayuda',taT.ta_libre));
      extra.appendChild(taEl('pre','ta-md',d.instruccion||''));
      return;
    }
    var t=d.tarea,f=d.ficha;
    if(t||f)cab.appendChild(taEl('p','ta-nombre',(f&&f.titulo)||t.titulo));
    if(t){
      var et=taEl('p','ta-etiquetas');
      et.appendChild(taEl('code','','st:'+t.id));
      et.appendChild(taEl('span','pr-et ta-m-'+t.marca,taT['ta_marca_'+t.marca]||t.marca));
      cab.appendChild(et);
    }
    if(!f){cab.appendChild(taEl('p','ayuda',t?taT.ta_sin_ficha:taT.ta_sin_tarea));return;}
    taRuta=f.ruta;
    cab.appendChild(taEl('p','tenue ta-ruta',f.ruta));
    if(f.historia){cr.appendChild(taEl('h4','',taT.ta_historia));cr.appendChild(taEl('p','ta-historia',f.historia));}
    var hechos=f.criterios.filter(function(c){return c.hecho;}).length,h=taEl('h4','',taT.ta_criterios+' ');
    if(f.criterios.length)h.appendChild(taEl('span','ta-progreso','· '+taT.ta_progreso.replace('{n}',hechos).replace('{total}',f.criterios.length)));
    cr.appendChild(h);
    if(!f.criterios.length)cr.appendChild(taEl('p','ayuda',taT.ta_sin_criterios));
    else{
      var ul=taEl('ul');
      f.criterios.forEach(function(c){
        var li=taEl('li',c.hecho?'ta-hecho':''),ca=document.createElement('input');
        ca.type='checkbox';ca.disabled=true;ca.checked=c.hecho;li.appendChild(ca);li.appendChild(taEl('span','',c.texto));ul.appendChild(li);
      });
      cr.appendChild(ul);
    }
    if(f.terminada.length){
      cr.appendChild(taEl('h4','',taT.ta_terminada));
      var ol=taEl('ol');f.terminada.forEach(function(x){ol.appendChild(taEl('li','',x));});cr.appendChild(ol);
    }
    var det=taEl('details');det.appendChild(taEl('summary','',taT.ta_ver_ficha));det.appendChild(taEl('pre','ta-md',f.markdown));
    if(f.recortado)det.appendChild(taEl('p','ayuda',taT.ta_recortado));
    extra.appendChild(det);
    $('ta-revisar').hidden=false;
  }
  function taCargar(){
    var ag=taAg=sel;$('ta-msg').textContent=taT.ta_cargando;
    return taPedir({op:'ficha'}).then(function(d){if(ag!==taAg)return;$('ta-msg').textContent='';taPintar(d);})
      .catch(function(m){if(ag===taAg)$('ta-msg').textContent=typeof m==='string'?m:taT.ta_error;});
  }
  taPest.addEventListener('click',function(){taMostrar(true,{foco:true});});
  $('ta-plegar').addEventListener('click',function(){taMostrar(false,{foco:true});});
  $('ta-actualizar').addEventListener('click',function(){taCargar();});
  $('ta-revisar').addEventListener('click',function(){
    if(!taRuta)return;
    accion({proyecto:sel,texto:taT.ta_mensaje_revisar.replace('{ruta}',function(){return taRuta;})})
      .then(function(){$('ta-msg').textContent=taT.ta_enviado;});
  });
  taSec.addEventListener('keydown',function(ev){
    if(ev.key!=='Escape'||ev.defaultPrevented||document.querySelector('dialog[open]'))return;
    ev.preventDefault();taMostrar(false,{foco:true});
  });
  function viSucio(){return !!viTexto&&!viTexto.readOnly&&viTexto.value!==viOriginal;}
  function viEstado(){viEst.textContent=viTexto?(viTexto.readOnly?visor.dataset.lectura:viSucio()?visor.dataset.singuardar:''):'';}
  function viError(m){viE.textContent=m||'';viE.hidden=!m;}
  function viLimpiar(){
    if(viBlob){URL.revokeObjectURL(viBlob);viBlob=null;}
    viCuerpo.textContent='';viTexto=viRes=null;viG.hidden=viR.hidden=true;viLeng.textContent='';viError('');
    viArmado=false;clearTimeout(viTArm);
  }
  function viPintarYa(){
    viPintar=0;if(!viTexto||!viRes)return;
    var v=viTexto.value;
    if(v.length>300000)viRes.textContent=v+'\\n';else viRes.innerHTML=resaltar(v,viLengAct)+'\\n';
    viRes.scrollTop=viTexto.scrollTop;viRes.scrollLeft=viTexto.scrollLeft;
  }
  function viEditor(d){
    var ed=document.createElement('div'),pre=document.createElement('pre'),ta=document.createElement('textarea');
    ed.className='ed';pre.setAttribute('aria-hidden','true');
    ta.spellcheck=false;ta.setAttribute('wrap','off');ta.setAttribute('autocapitalize','off');ta.setAttribute('aria-labelledby','vi-t');
    ta.value=d.contenido;ta.readOnly=!d.editable;
    ed.appendChild(pre);ed.appendChild(ta);viCuerpo.appendChild(ed);
    viTexto=ta;viRes=pre;viOriginal=d.contenido;viLengAct=d.lenguaje||'';viLeng.textContent=d.lenguaje||'';
    viG.hidden=!d.editable;
    ta.addEventListener('input',function(){viEstado();if(!viPintar)viPintar=requestAnimationFrame(viPintarYa);});
    ta.addEventListener('scroll',function(){pre.scrollTop=ta.scrollTop;pre.scrollLeft=ta.scrollLeft;});
    ta.addEventListener('keydown',function(ev){
      if((ev.metaKey||ev.ctrlKey)&&(ev.key==='s'||ev.key==='S')){ev.preventDefault();viGuardar();return;}
      if(ev.key==='Tab'&&!ev.shiftKey&&!ev.altKey&&!ev.metaKey&&!ev.ctrlKey&&!ta.readOnly){
        ev.preventDefault();ta.setRangeText('    ',ta.selectionStart,ta.selectionEnd,'end');
        ta.dispatchEvent(new Event('input'));
      }
    });
    viPintarYa();viEstado();
  }
  function viAbrir(ruta,origen){
    viOrigen=origen||viOrigen;viLimpiar();viRuta=ruta;$('vi-t').textContent=ruta;viEst.textContent=visor.dataset.cargando;
    if(!visor.open)visor.showModal();
    return arJson({op:'leer',ruta:ruta}).then(function(d){
      if(viRuta!==ruta)return;
      viMtime=d.mtime||'';viEst.textContent='';
      if(d.tipo==='texto'){viEditor(d);viTexto.focus({preventScroll:true});viTexto.setSelectionRange(0,0);return;}
      if(d.tipo==='imagen'||d.tipo==='pdf'){
        return arPedir({op:'crudo',ruta:ruta}).then(function(r){if(!r.ok)throw visor.dataset.error;return r.blob();}).then(function(b){
          if(viRuta!==ruta)return;
          viBlob=URL.createObjectURL(new Blob([b],{type:d.mime}));
          var el=document.createElement(d.tipo==='pdf'?'iframe':'img');
          el.src=viBlob;if(d.tipo==='pdf')el.title=ruta;else el.alt=ruta;
          viCuerpo.appendChild(el);viC.focus({preventScroll:true});
        });
      }
      var p=document.createElement('p');p.className='tenue';
      p.textContent=d.tipo==='grande'?visor.dataset.grande:visor.dataset.binario;
      viCuerpo.appendChild(p);viC.focus({preventScroll:true});
    }).catch(function(m){viEst.textContent='';viError(typeof m==='string'?m:visor.dataset.error);viC.focus({preventScroll:true});});
  }
  function viGuardar(){
    if(!viTexto||viTexto.readOnly)return;
    if(!viSucio()){viEst.textContent=visor.dataset.sincambios;return;}
    var texto=viTexto.value,ruta=viRuta;viG.disabled=true;
    arJson({op:'guardar',ruta:ruta,texto:texto,mtime:viMtime}).then(function(d){
      if(viRuta!==ruta)return;
      viMtime=d.mtime;viOriginal=texto;viError('');viR.hidden=true;viEstado();
      if(!viSucio())viEst.textContent=visor.dataset.guardado;
    }).catch(function(m){viError(typeof m==='string'?m:visor.dataset.error);viR.hidden=false;})
      .then(function(){viG.disabled=false;});
  }
  function viCerrar(){
    if(viSucio()&&!viArmado){
      viArmado=true;viError(visor.dataset.descartar);clearTimeout(viTArm);
      viTArm=setTimeout(function(){viArmado=false;viError('');},5000);
      return false;
    }
    viLimpiar();viRuta=null;visor.close();
    if(viOrigen&&viOrigen.isConnected)viOrigen.focus({preventScroll:true});
    return true;
  }
  viG.addEventListener('click',viGuardar);
  viR.addEventListener('click',function(){viArmado=true;viAbrir(viRuta);});
  viC.addEventListener('click',viCerrar);
  visor.addEventListener('cancel',function(ev){ev.preventDefault();viCerrar();});
  hora();
  setInterval(propsCargar,4000);
  setInterval(function(){cargarTerm(false);},1500);
  setInterval(function(){cargarLista().then(cargarFicha);},4000);
  // ── Voz: órdenes con «Dixi». Intérprete puro: se prueba con Node en tests/voz.sh.
  function normalizarVoz(t){
    return String(t||'').replace(/ß/g,'ss').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase()
      .replace(/[^a-z0-9]+/g,' ').trim();
  }
  function prepararFrases(textos){
    var f={};
    Object.keys(textos).forEach(function(k){
      f[k]=String(textos[k]).split('|').map(function(x){return normalizarVoz(x).split(' ').filter(Boolean);})
        .filter(function(x){return x.length;}).sort(function(a,b){return b.length-a.length;});
    });
    return f;
  }
  function encontrarVoz(pal,frases){
    for(var i=0;i<pal.length;i++)for(var j=0;j<(frases||[]).length;j++){
      var fr=frases[j],k=0;while(k<fr.length&&pal[i+k]===fr[k])k++;
      if(k===fr.length)return {ini:i,fin:i+k};
    }
    return null;
  }
  function parecidoVoz(a,b){
    if(!a||!b)return 0;if(a===b)return 1;
    if((a.length>=3&&b.indexOf(a)>=0)||(b.length>=3&&a.indexOf(b)>=0))return 0.9;
    var m=a.length,n=b.length,d=[],i,j;
    for(i=0;i<=m;i++)d[i]=[i];
    for(j=1;j<=n;j++)d[0][j]=j;
    for(i=1;i<=m;i++)for(j=1;j<=n;j++)d[i][j]=Math.min(d[i-1][j]+1,d[i][j-1]+1,d[i-1][j-1]+(a[i-1]===b[j-1]?0:1));
    return 1-d[m][n]/Math.max(m,n);
  }
  var ORDENES_VOZ=['marcar_seguros','marcar_todos','ejecutar','terminal','nuevo','ajustes','agente'];
  // Órdenes dentro de un agente (frases voz_o_* de data-textos). p_* abre una pestaña lateral y
  // t_* pulsa una tecla en la consola del agente.
  var ORDENES_EXTRA=['detener','encender','dictar','enviar','borrar','cerrar_lateral','p_terminal','p_archivos',
      'p_cambios','p_pr','p_pruebas','p_tarea','t_enter','t_escape','t_1','t_2','t_3','ayuda'],
      TECLAS_VOZ={t_enter:'Enter',t_escape:'Escape',t_1:'1',t_2:'2',t_3:'3'};
  function interpretarVoz(texto,frases,agentes,despierto){
    var pal=normalizarVoz(texto).split(' ').filter(Boolean),r={despierta:!!despierto,accion:null,agente:null,opciones:[]};
    var w=encontrarVoz(pal,frases.despertar);
    if(w){r.despierta=true;pal=pal.slice(w.fin);}
    else if(!despierto)return r;
    if(!pal.length)return r;
    r.oido=pal.join(' ');
    if(despierto){
      if(encontrarVoz(pal,frases.si)){r.accion='si';return r;}
      if(encontrarVoz(pal,frases.no)){r.accion='no';return r;}
    }
    // «siguiente agente» / «agente anterior»: van antes que «agente», que también casaría.
    if(frases.siguiente&&encontrarVoz(pal,frases.siguiente)){r.accion='agente';r.paso=1;return r;}
    if(frases.anterior&&encontrarVoz(pal,frases.anterior)){r.accion='agente';r.paso=-1;return r;}
    for(var e=0;e<ORDENES_EXTRA.length;e++){
      var ox=ORDENES_EXTRA[e];
      if(!frases[ox]||!encontrarVoz(pal,frases[ox]))continue;
      if(ox.indexOf('p_')===0){r.accion='pestana';r.pestana=ox.slice(2);}
      else if(ox.indexOf('t_')===0){r.accion='tecla';r.tecla=TECLAS_VOZ[ox];}
      else r.accion=ox;
      return r;
    }
    for(var i=0;i<ORDENES_VOZ.length;i++){
      var m=encontrarVoz(pal,frases[ORDENES_VOZ[i]]);
      if(!m)continue;
      r.accion=ORDENES_VOZ[i];
      if(r.accion==='agente'){
        var dicho=pal.slice(m.fin).join('');
        // Cada agente es su nombre o {n, voz:[nombre, apodo]}; vale el nombre entero o una palabra
        // suya de 4+ letras («sr22» en «sys_SR22»), que cuenta un poco menos.
        var notas=(agentes||[]).map(function(x){
          var n=typeof x==='string'?x:x.n,voz=typeof x==='string'?[x]:(x.voz||[x.n]),p=0;
          voz.forEach(function(v){
            var nv=normalizarVoz(v),ws=nv.split(' ');
            p=Math.max(p,parecidoVoz(dicho,nv.replace(/ /g,'')));
            if(ws.length>1)ws.forEach(function(w){if(w.length>=4)p=Math.max(p,0.95*parecidoVoz(dicho,w));});
          });
          return {n:n,p:p};
        })
          .filter(function(x){return x.p>=0.6;}).sort(function(a,b){return b.p-a.p;});
        if(notas.length===1||(notas.length>1&&notas[0].p-notas[1].p>=0.05))r.agente=notas[0].n;
        else r.opciones=notas.map(function(x){return x.n;});
      }
      return r;
    }
    r.accion='desconocida';
    return r;
  }
  // Mientras se dicta, cada frase va a la caja tal cual; «Dixi» seguido de enviar, terminar o borrar
  // cierra el dictado con esa orden (lo dicho antes de «Dixi» se añade igual). «Dixi» sin una de esas
  // órdenes detrás se queda como texto («Dixi Tower es…»).
  function dictadoVoz(texto,frases){
    var tk=String(texto||'').trim().split(/\\s+/).filter(Boolean),
        desp=(frases.despertar||[]).filter(function(x){return x.length===1;}).map(function(x){return x[0];});
    for(var i=0;i<tk.length;i++){
      if(desp.indexOf(normalizarVoz(tk[i]))<0)continue;
      var antes=tk.slice(0,i).join(' '),resto=normalizarVoz(tk.slice(i+1).join(' ')).split(' ').filter(Boolean);
      if(!resto.length)return {texto:antes,orden:null};
      var ords=['enviar','terminar','borrar'];
      for(var j=0;j<ords.length;j++){var m=frases[ords[j]]&&encontrarVoz(resto,frases[ords[j]]);if(m&&m.ini<=1)return {texto:antes,orden:ords[j]};}
      break;
    }
    return {texto:tk.join(' '),orden:null};
  }
  // El agente al que ir desde `actual` en la lista visible, con vuelta al principio o al final.
  function pasoAgente(nombres,actual,paso){
    var n=(nombres||[]).length;if(!n)return null;
    var i=nombres.indexOf(actual);
    if(i<0)return nombres[paso>0?0:n-1];
    return nombres[((i+paso)%n+n)%n];
  }

  // ── Voz: escucha. Solo reconocimiento en el equipo (processLocally): nunca se envía audio a la nube.
  var vozEl=$('voz-estado'),vozT=JSON.parse(vozEl.dataset.textos),
      vozFrases=prepararFrases(Object.assign(JSON.parse(vozEl.dataset.frases),{siguiente:vozT.n_siguiente||'',anterior:vozT.n_anterior||''},Object.keys(vozT).reduce(function(o,k){if(k.indexOf('o_')===0)o[k.slice(2)]=vozT[k];return o;},{}))),
      vozDictado=null,
      vozRec=null,vozFlujo=null,vozActiva=false,vozPausa=0,vozHablando=false,vozDespierto=0,vozPendiente=null,vozPendienteHasta=0,vozDesde=0,vozFrase=null,vozReinicios=0,vozUltErr='';
  // Vigilante: el reconocimiento en el equipo de Chrome puede detectar voz y no devolver texto ni
  // terminar nunca (ni con abort). Tras VOZ_COLGADA ms sin eventos con voz detectada, la sesión se da
  // por colgada y se abre otra; tras VOZ_COLGADAS seguidas se avisa siempre. Si la pista del micrófono
  // elegido hace que Chrome aborte al instante, las siguientes sesiones arrancan sin pista.
  var VOZ_COLGADA=15000,VOZ_COLGADAS=3,vozColgadas=0,vozSinPista=false;
  function vozMostrar(t){vozEl.textContent=t||'';vozEl.hidden=!t;}
  // Con «Mostrar lo que oye», qué le pasa al reconocimiento: micrófono, sonido, voz, texto
  // provisional, errores y reinicios. Así se ve por qué una orden no llega.
  function vozDiag(t){if(localStorage.getItem('torre.voz.ver')==='1')vozMostrar(vozT.escuchando+' · '+t);}
  function vozReinicio(){return vozT.d_reinicio.replace('{n}',vozReinicios)+(vozUltErr?' · '+vozUltErr:'');}
  function vozSoltarMic(){if(vozFlujo){vozFlujo.getTracks().forEach(function(x){x.stop();});vozFlujo=null;}}
  function vozDetener(){var r=vozRec;vozRec=null;if(r){try{r.abort();}catch(e){}}vozSoltarMic();}
  function vozArrancar(){
    if(!vozActiva||vozPausa||vozHablando||vozRec||!Rec)return;
    (vozSinPista?{then:function(f){f(null);}}:abrirMic()).then(function(s){
      if(!vozActiva||vozPausa||vozHablando||vozRec){if(s)s.getTracks().forEach(function(x){x.stop();});return;}
      vozFlujo=s;var r=new Rec();vozRec=r;vozDesde=Date.now();
      var vivo=Date.now(),conVoz=false,muerta=false,oyoAudio=false,conPista=false,error='';
      r.lang=idiomaVoz();r.continuous=true;r.interimResults=localStorage.getItem('torre.voz.ver')==='1';r.processLocally=true;
      r.onresult=function(ev){
        if(muerta)return;vivo=Date.now();
        var res=ev.results[ev.results.length-1];if(!res)return;
        vozColgadas=0;
        if(res.isFinal)vozOir(res[0].transcript);
        else vozDiag(vozT.d_provisional.replace('{texto}',function(){return String(res[0].transcript).trim();}));
      };
      r.onaudiostart=function(){if(muerta)return;vivo=Date.now();oyoAudio=true;vozUltErr='';vozDiag(vozT.d_audio);};
      r.onsoundstart=function(){if(muerta)return;vivo=Date.now();vozDiag(vozT.d_sonido);};
      r.onspeechstart=function(){if(muerta)return;vivo=Date.now();conVoz=true;vozDiag(vozT.d_habla);};
      r.onspeechend=function(){if(!muerta)vivo=Date.now();};
      r.onerror=function(ev){
        if(muerta)return;error=ev.error||'';
        vozUltErr=vozT.d_error.replace('{error}',function(){return ev.error||'?';});vozDiag(vozUltErr);
        if(['not-allowed','service-not-allowed','language-not-supported'].indexOf(ev.error)>=0){vozActiva=false;vozMostrar(vozT.no_local+(localStorage.getItem('torre.voz.ver')==='1'?' · '+vozUltErr:''));}
      };
      r.onend=function(){
        if(vozRec!==r||muerta)return;
        clearInterval(vig);
        if(conPista&&!oyoAudio&&error==='aborted')vozSinPista=true;
        vozRec=null;vozSoltarMic();vozReinicios++;vozDiag(vozT.d_reinicio.replace('{n}',vozReinicios)+(vozUltErr?' · '+vozUltErr:''));
        // Una sesión que se corta enseguida (sin micrófono, sin audio) no se reintenta en bucle.
        setTimeout(vozArrancar,Date.now()-vozDesde<1500?5000:300);
      };
      var vig=setInterval(function(){
        if(vozRec!==r||muerta){clearInterval(vig);return;}
        if(!conVoz||Date.now()-vivo<=VOZ_COLGADA)return;
        clearInterval(vig);muerta=true;vozColgadas++;
        try{r.abort();}catch(e){}
        vozRec=null;vozSoltarMic();
        if(vozColgadas>=VOZ_COLGADAS)vozMostrar(vozT.sin_texto);else vozDiag(vozT.d_colgada);
        setTimeout(vozArrancar,300);
      },1000);
      var p=s&&s.getAudioTracks()[0];
      try{if(p){conPista=true;try{r.start(p);}catch(e){conPista=false;r.start();}}else r.start();}catch(e){vozRec=null;vozSoltarMic();}
      if(vozColgadas>=VOZ_COLGADAS)vozMostrar(vozT.sin_texto);
      else if(!(vozDespierto>Date.now())){vozMostrar(vozT.escuchando);if(vozColgadas)vozDiag(vozT.d_colgada);else if(vozReinicios)vozDiag(vozReinicio());}
    });
  }
  function pausarEscucha(){vozPausa++;vozDetener();}
  function reanudarEscucha(){if(vozPausa>0)vozPausa--;setTimeout(vozArrancar,300);}
  function vozDecir(t,luego){
    // Con «Mostrar lo que oye», la frase oída sigue a la vista junto a la respuesta.
    vozMostrar(window.vozVisto?t+' · '+window.vozVisto:t);
    if(localStorage.getItem('torre.voz.habla')==='0'||!window.speechSynthesis){if(luego)luego();return;}
    vozHablando=true;vozDetener();
    var u=new SpeechSynthesisUtterance(t);u.lang=document.documentElement.dataset.voz;
    // La frase queda referenciada mientras suena: sin eso Chrome a veces la recoge y nunca dispara
    // onend. Plan B por tiempo por si aun así no llega: la escucha siempre se retoma.
    var fin=function(){if(!vozHablando)return;vozHablando=false;vozFrase=null;if(luego)luego();vozArrancar();};
    vozFrase=u;u.onend=fin;u.onerror=fin;
    setTimeout(fin,Math.min(15000,2500+String(t).length*90));
    speechSynthesis.cancel();speechSynthesis.speak(u);
  }
  function vozOir(texto){
    window.vozVisto='';
    if(localStorage.getItem('torre.voz.ver')==='1'){window.vozVisto=vozT.oido.replace('{texto}',function(){return String(texto).trim();});vozMostrar(window.vozVisto);}
    if(vozDictado&&(vozDictado!==sel||form.hidden))vozDictadoFin();
    if(vozDictado){
      var d=dictadoVoz(texto,vozFrases);
      if(d.texto){var v=txt.value;txt.value=(v&&!/\\s$/.test(v)?v+' ':v)+d.texto;borradores[sel]=txt.value;}
      if(d.orden==='enviar'){vozDictadoFin();vozEnviar();}
      else if(d.orden==='terminar'){vozDictadoFin();vozDecir(vozT.ok_terminar);}
      else if(d.orden==='borrar'){txt.value='';borradores[sel]='';vozDecir(vozT.ok_borrar,function(){vozMostrar(vozT.dictando);});}
      else if(!window.vozVisto)vozMostrar(vozT.dictando);
      return;
    }
    var ahora=Date.now(),pendiente=vozPendiente&&ahora<vozPendienteHasta?vozPendiente:null;
    var nombres=items().map(function(b){return b.dataset.p;}),
        candidatos=items().map(function(b){return b.dataset.apodo?{n:b.dataset.p,voz:[b.dataset.p,b.dataset.apodo]}:b.dataset.p;});
    var r=interpretarVoz(texto,vozFrases,candidatos,!!pendiente||vozDespierto>ahora);
    if(!r.despierta)return;
    vozDespierto=0;
    if(pendiente){vozPendiente=null;if(r.accion==='si')pendiente();else vozDecir(vozT.cancelado);return;}
    vozPendiente=null;
    if(r.accion===null){vozDecir(vozT.hola,function(){vozDespierto=Date.now()+8000;vozMostrar(vozT.te_escucho);});return;}
    vozHacer(r,nombres);
  }
  // Dictado por voz: la escucha de «Dixi» escribe en la caja del agente hasta «Dixi, envía» o «Dixi, termina».
  function vozDictadoFin(){vozDictado=null;sugerir(propuesta);vozMostrar(vozT.escuchando);}
  function vozEnviar(){
    if(!sel||form.hidden){vozDecir(sel?vozT.apagado:vozT.sin_agente);return;}
    if(!txt.value.trim()){vozDecir(vozT.nada_enviar);return;}
    vozDecir(vozT.ok_enviar);form.requestSubmit();
  }
  // Cómo se nombra un agente al hablar: su apodo, si tiene.
  function vozNombre(p){var b=items().filter(function(x){return x.dataset.p===p;})[0];return (b&&b.dataset.apodo)||p;}
  function vozHacer(r,nombres){
    var a=r.accion;
    if(a==='ajustes'){
      // Con el diálogo ya abierto (p. ej. al marcar «Mostrar lo que oye») lo dice en vez de callar.
      if(aj.open)vozDecir(vozT.ajustes_abiertos);else{vozDecir(vozT.ok_ajustes);abrirAjustes(null);}
    }
    else if(a==='nuevo'){vozDecir(vozT.ok_nuevo);$('abrir-nuevo').click();}
    else if(a==='agente'){
      if(r.paso){
        var ir=pasoAgente(visibles().map(function(b){return b.dataset.p;}),sel,r.paso);
        if(ir){vozDecir(vozT.ok_agente.replace('{agente}',function(){return vozNombre(ir);}));elegir(ir);}
        else vozDecir(vozT.sin_agentes);
      }
      else if(r.agente){vozDecir(vozT.ok_agente.replace('{agente}',function(){return vozNombre(r.agente);}));elegir(r.agente);}
      else vozDecir(vozT.agente_no.replace('{opciones}',function(){return (r.opciones.length?r.opciones:nombres).slice(0,5).map(vozNombre).join(', ');}));
    }
    else if(a==='terminal'){
      if(bEj&&!bEj.hidden&&!bEj.disabled){vozDecir(vozT.ok_terminal);bEj.click();}else vozDecir(vozT.nada_terminal);
    }
    else if(a==='marcar_seguros'){$('p-todos').click();vozDecir(vozT.ok_marcar_seguros);}
    else if(a==='marcar_todos'){
      [].forEach.call(shProps.querySelectorAll('li'),function(li){
        var c=li.querySelector('.p-sel');
        if(c&&!c.disabled&&li.dataset.ejec==='1'&&!c.checked){c.checked=true;c.dispatchEvent(new Event('change',{bubbles:true}));}
      });
      vozDecir(vozT.ok_marcar_todos);
    }
    else if(a==='ejecutar'){
      var l=elegidos();
      if(!l.length){vozDecir(vozT.nada_seleccionado);return;}
      var riesgo=l.some(function(li){return li.dataset.riesgo==='1';});
      // Ejecutar comandos pide confirmación de voz; con riesgo, el botón necesita su segundo clic.
      vozPendiente=function(){vozDecir(vozT.ok_ejecutar);pEj.click();if(riesgo)setTimeout(function(){pEj.click();},700);};
      vozPendienteHasta=Date.now()+15000;
      vozDecir((riesgo?vozT.confirmar_riesgo:vozT.confirmar_ejecutar).replace('{n}',l.length));
    }
    else if(a==='dictar'){
      if(!sel||form.hidden){vozDecir(sel?vozT.apagado:vozT.sin_agente);return;}
      vozDictado=sel;txt.placeholder=txt.dataset.escuchando;
      vozDecir(vozT.ok_dictar,function(){if(vozDictado)vozMostrar(vozT.dictando);});
    }
    else if(a==='enviar')vozEnviar();
    else if(a==='borrar'){txt.value='';if(sel)borradores[sel]='';vozDecir(vozT.ok_borrar);}
    else if(a==='pestana'){
      if(!sel){vozDecir(vozT.sin_agente);return;}
      if($('lateral').hidden){vozDecir(vozT.sin_pestanas);return;}
      var pb=$({terminal:'sh',archivos:'ar',cambios:'cb',pr:'pr',pruebas:'pb',tarea:'ta'}[r.pestana]+'-pestana');
      vozDecir(vozT.ok_pestana.replace('{pestana}',function(){return pb.firstChild.textContent.trim();}));
      if(!pb.hidden)pb.click();
    }
    else if(a==='cerrar_lateral'){
      var ab=['sh','ar','cb','pr','pb','ta'].filter(function(k){var x=$(k+'-plegar');return x&&x.getAttribute('aria-expanded')==='true';})[0];
      if(ab){vozDecir(vozT.ok_cerrar_lateral);$(ab+'-plegar').click();}else vozDecir(vozT.nada_lateral);
    }
    else if(a==='detener'){
      if(!sel||form.hidden){vozDecir(sel?vozT.apagado:vozT.sin_agente);return;}
      // Detener a un agente pide confirmación de voz, como ejecutar comandos.
      var pd=sel;
      vozPendiente=function(){vozDecir(vozT.ok_detener);accion({proyecto:pd,detener:true});};
      vozPendienteHasta=Date.now()+15000;
      vozDecir(vozT.confirmar_detener.replace('{agente}',function(){return vozNombre(pd);}));
    }
    else if(a==='encender'){
      if(!sel){vozDecir(vozT.sin_agente);return;}
      if($('apagado').hidden){vozDecir(vozT.ya_encendido);return;}
      vozDecir(vozT.ok_encender);$('reanudar').click();
    }
    else if(a==='tecla'){
      if(!sel||form.hidden){vozDecir(sel?vozT.apagado:vozT.sin_agente);return;}
      vozDecir(vozT.ok_tecla.replace('{tecla}',function(){return r.tecla;}));accion({proyecto:sel,tecla:r.tecla});
    }
    else if(a==='ayuda')vozDecir(vozT.lista);
    else{
      // Dice la ayuda y, escrito, lo que oyó: así se ve si el reconocimiento transcribió otra cosa.
      vozDecir(vozT.no_entendi);
      if(r.oido)vozMostrar(vozT.no_entendi+' '+vozT.oido.replace('{texto}',function(){return r.oido;}));
    }
  }
  function activarEscucha(){
    if(!Rec||typeof Rec.available!=='function'){vozMostrar(vozT.no_local);return;}
    var opc={langs:[idiomaVoz()],processLocally:true};
    Rec.available(opc).then(function(e){
      if(e==='available'){vozActiva=true;vozArrancar();}
      else if((e==='downloadable'||e==='downloading')&&typeof Rec.install==='function'){
        vozMostrar(vozT.descargando);
        Rec.install(opc).then(function(ok){if(ok){vozActiva=true;vozArrancar();}else vozMostrar(vozT.no_local);})
          .catch(function(){vozMostrar(vozT.no_local);});
      }
      else vozMostrar(vozT.no_local);
    }).catch(function(){vozMostrar(vozT.no_local);});
  }
  function desactivarEscucha(){vozActiva=false;vozPendiente=null;vozDespierto=0;vozDetener();vozMostrar('');}
  // Botón de la barra lateral: activa o desactiva la escucha sin entrar en Configuración.
  function escuchaBoton(){
    var b=$('escucha');if(!b)return;
    var si=localStorage.getItem('torre.voz')==='1',t=b.dataset.titulo+': '+(si?b.dataset.on:b.dataset.off);
    b.setAttribute('aria-pressed',si?'true':'false');b.setAttribute('title',t);b.setAttribute('aria-label',t);
  }
  $('escucha').addEventListener('click',function(){
    var si=localStorage.getItem('torre.voz')!=='1';
    localStorage.setItem('torre.voz',si?'1':'0');
    if($('aj-voz'))$('aj-voz').checked=si;
    if(si)activarEscucha();else desactivarEscucha();
    escuchaBoton();
  });
  escuchaBoton();
  if(localStorage.getItem('torre.voz')==='1')activarEscucha();

})();
"""


def pagina(idioma):
    t = CAT[idioma]
    e = html.escape
    cp = info_carpeta()
    aviso_carpeta = (f'<div id="aviso-carpeta" role="status"{"" if cp["elegir"] else " hidden"}>'
                     f'<p><strong>{e(t["aviso_carpeta_titulo"])}</strong> {e(t["aviso_carpeta_texto"].format(carpeta=cp["efectiva"]))}</p>'
                     f'<button type="button" class="b primario" id="aviso-carpeta-abrir">{e(t["aviso_carpeta_boton"])}</button></div>')
    alternos = "".join(f'<link rel="alternate" hreflang="{i}" href="/{i}/">' for i in IDIOMAS)
    items = "".join(
        f'<li><a href="/{i}/" lang="{i}" hreflang="{i}"' + (' aria-current="page"' if i == idioma else "")
        + f">{e(CAT[i]['idioma_nombre'])}</a></li>"
        for i in IDIOMAS
    )
    selector = (f'<details class="idioma" data-selector-idioma><summary aria-label="{e(t["idioma_actual"].replace("{nombre}", t["idioma_nombre"]), quote=True)}">{idioma.upper()}</summary><ul>{items}</ul></details>')
    opciones = "".join(f'<option value="{v}">{e(t["orden_" + v])}</option>' for v in ("atencion", "nombre", "reciente"))
    op_motor = "".join(f'<option value="{m}">{e(nombre_motor(t, m))}</option>' for m in config.motores_disponibles())
    op_autonomia = "".join(f'<option value="{a}">{e(t["autonomia_" + a])}</option>' for a in config.AUTONOMIAS)
    op_relevo = "".join(f'<option value="{r}">{e(t["relevo_" + r])}</option>' for r in config.RELEVOS)
    teclas = "".join(
        f'<button type="button" class="b" data-tecla="{k}">{e(v)}</button>'
        for k, v in (("Enter", "Enter"), ("Escape", t["tecla_esc"]), ("Tab", "Tab ⇥"), ("Up", "↑"), ("Down", "↓"))
    )
    url_tablero = config.tablero()
    enlace_tablero = (f'    <a href="{e(url_tablero, quote=True)}" target="_blank" rel="noopener">{e(t["tablero"])}</a>'
                      if url_tablero else "")
    return f"""<!doctype html>
<html lang="{idioma}" data-voz="{e(t["voz_locale"], quote=True)}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{e(t["titulo_pagina"])}</title>
<meta name="description" content="{e(t["descripcion"], quote=True)}">
<meta name="robots" content="noindex">
<meta name="panel-token" content="{TOKEN}">
<link rel="canonical" href="/{idioma}/">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
{alternos}<link rel="alternate" hreflang="x-default" href="/">
<style>{CSS}</style>
</head>
<body>
<div class="app">
<aside aria-label="{e(t["agentes"], quote=True)}">
  <div id="lado-sep" role="separator" aria-orientation="vertical" aria-controls="lado" tabindex="0" aria-label="{e(t["lado_ancho"], quote=True)}" aria-valuemin="240" aria-valuemax="900" aria-valuenow="330" data-texto="{e(t["term_ancho_valor"], quote=True)}" title="{e(t["term_ancho_ayuda"], quote=True)}"></div>
  <div class="marca" title="{e(t["subtitulo"], quote=True)}"><h1><img src="/favicon.svg" alt="" width="22" height="22">{e(t["encabezado"])}</h1><p>{e(t["subtitulo"])}</p></div>
  <div class="controles">
    <div class="cr">
      <input type="search" id="filtro" placeholder="{e(t["filtro"], quote=True)}" aria-label="{e(t["filtro"], quote=True)}" autocomplete="off">
      <label class="ord"><span class="vh">{e(t["orden"])}</span><select id="orden" title="{e(t["orden"], quote=True)}">{opciones}</select></label>
    </div>
    <div class="cr">
      <button type="button" class="b primario" id="abrir-nuevo">{e(t["nuevo"])}</button>
      <span class="cr-g">
      <button type="button" class="b" id="abrir-config">{e(t["config_boton"])}</button>
      <button type="button" class="b" id="escucha" aria-pressed="false" aria-label="{e(t["escucha_boton"] + ": " + t["escucha_off"], quote=True)}" title="{e(t["escucha_boton"] + ": " + t["escucha_off"], quote=True)}" data-titulo="{e(t["escucha_boton"], quote=True)}" data-on="{e(t["escucha_on"], quote=True)}" data-off="{e(t["escucha_off"], quote=True)}"><svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 10a7 7 0 0 0 14 0M12 17v5M8 22h8"/></svg></button>
      <button type="button" class="b" id="densidad" aria-pressed="false" aria-label="{e(t["densidad"] + ": " + t["densidad_compacta"], quote=True)}" title="{e(t["densidad"] + ": " + t["densidad_compacta"], quote=True)}" data-titulo="{e(t["densidad"], quote=True)}" data-compacta="{e(t["densidad_compacta"], quote=True)}" data-comoda="{e(t["densidad_comoda"], quote=True)}"><span aria-hidden="true">☰</span></button></span>
    </div>
  </div>
  <p id="voz-estado" class="tenue voz" role="status" hidden data-frases="{e(json.dumps({a: t["voz_f_" + a] for a in VOZ_ACCIONES}, ensure_ascii=False), quote=True)}" data-textos="{e(json.dumps({k[4:]: v for k, v in t.items() if k.startswith("voz_") and not k.startswith("voz_f_")}, ensure_ascii=False), quote=True)}"></p>
  <div id="lado">
{lista(idioma)}
  </div>
  <div class="pie">
    <span>{e(t["actualizado"])} <time id="reloj"></time><span class="at"> · {e(t["atajos"])}</span></span>
{enlace_tablero}
    {selector}
  </div>
</aside>
<main>
  {aviso_carpeta}
  <div id="fuera" role="status"><span class="f-suave">{e(t["reconectando"])}</span><span class="f-duro">{e(t["sin_conexion"])}</span><button type="button" class="b" id="reintentar">{e(t["reintentar"])}</button></div>
  <p id="vacio">{e(t["elige"])}</p>
  <div id="detalle" hidden>
    <div id="ficha"></div>
    <div class="barra">
      <h3>{e(t["consola"])}</h3>
      <span class="term-botones">
        <button type="button" class="b" id="b-term" aria-expanded="false" aria-controls="shell" hidden>{e(t["term_boton"])}</button>
        <button type="button" class="b primario" id="b-ejecutar" data-plantilla="{e(t["term_ejecutar"], quote=True)}" hidden>{e(t["term_ejecutar"].format(n=0))}</button>
      </span>
      <span class="letra">
        <button type="button" class="b" id="menor" aria-label="{e(t["letra_menor"], quote=True)}" title="{e(t["letra_menor"], quote=True)}">A−</button>
        <button type="button" class="b" id="mayor" aria-label="{e(t["letra_mayor"], quote=True)}" title="{e(t["letra_mayor"], quote=True)}">A+</button>
      </span>
    </div>
    <pre id="term" tabindex="0"></pre>
    <form id="consola">
      <ul id="sugerencias" role="listbox" aria-label="{e(t["comandos"], quote=True)}" data-proyecto="{e(t["comando_proyecto"], quote=True)}" data-usuario="{e(t["comando_usuario"], quote=True)}" data-motor="{e(t["comando_motor"], quote=True)}" hidden></ul>
      <textarea name="texto" rows="2" placeholder="{e(t["escribir"], quote=True)}" aria-label="{e(t["escribir"], quote=True)}" data-base="{e(t["escribir"], quote=True)}" data-sugerida="{e(t["sugerida"], quote=True)}" data-escuchando="{e(t["dictado_escuchando"], quote=True)}"></textarea>
      <div class="botones">
        <button type="submit" class="b primario">{e(t["enviar"])}</button>
        <button type="button" class="b" id="dictar" title="{e(t["dictado_aviso"], quote=True)}"><svg viewBox="0 0 16 16" width="13" height="13" aria-hidden="true"><path fill="currentColor" d="M8 10.5a2.5 2.5 0 0 0 2.5-2.5V4a2.5 2.5 0 0 0-5 0v4A2.5 2.5 0 0 0 8 10.5Zm4-2.5a.75.75 0 0 1 1.5 0 5.5 5.5 0 0 1-4.75 5.45V15a.75.75 0 0 1-1.5 0v-1.55A5.5 5.5 0 0 1 2.5 8 .75.75 0 0 1 4 8a4 4 0 0 0 8 0Z"/></svg> {e(t["dictar"])}</button>
        <button type="button" class="b" id="adjuntar" title="{e(t["ruta_aviso"], quote=True)}">{e(t["ruta_boton"])}</button>
        <span class="teclas"><span class="tenue">{e(t["teclas"])}</span>{teclas}</span>
        <button type="button" class="b peligro" data-detener data-normal="{e(t["detener"], quote=True)}" data-confirmar="{e(t["confirmar"], quote=True)}">{e(t["detener"])}</button>
      </div>
      <details id="caja-ayuda">
        <summary>{e(t["caja_ayuda"])}</summary>
        <p class="ayuda discreta">{e(t["teclado"])}</p>
        <p class="ayuda discreta">{e(t["adjuntos_ayuda"])}</p>
      </details>
      <p class="ayuda" id="ayuda-adjunto" role="status" data-subiendo="{e(t["adjunto_subiendo"], quote=True)}" data-error="{e(t["adjunto_error"], quote=True)}" data-grande="{e(t["adjunto_grande"], quote=True)}" data-carpeta="{e(t["adjunto_carpeta"], quote=True)}" hidden></p>
      <p class="ayuda" id="ayuda-dictado" role="status" data-permiso="{e(t["dictado_permiso"], quote=True)}" data-sinaudio="{e(t["dictado_sin_audio"], quote=True)}" hidden></p>
    </form>
    <div id="apagado" hidden>
      <span>{e(t["pantalla_vacia"])}</span>
      <button type="button" class="b primario" id="reanudar" data-normal="{e(t["reanudar"], quote=True)}" data-ocupado="{e(t["reanudando"], quote=True)}">{e(t["reanudar"])}</button>
      <button type="button" class="b peligro" id="eliminar" data-normal="{e(t["eliminar"], quote=True)}" data-confirmar="{e(t["confirmar"], quote=True)}">{e(t["eliminar"])}</button>
      <span id="r-error" role="alert" data-generico="{e(t["error_reanudar"], quote=True)}" hidden></span>
    </div>
  </div>
</main>
<div id="lateral" hidden>
  <div class="pestanas">
    <button type="button" class="sh-pestana" id="sh-pestana" aria-controls="shell" aria-expanded="false" aria-label="{e(t["term_pestana_aria_vacia"], quote=True)}" data-plantilla="{e(t["term_pestana_aria"], quote=True)}" data-vacia="{e(t["term_pestana_aria_vacia"], quote=True)}" data-cola="{e(t["term_pestana_aria_cola"], quote=True)}">{e(t["term_boton"])} <span id="sh-pestana-n" hidden></span></button>
  <button type="button" class="sh-pestana ar-pestana" id="ar-pestana" aria-controls="archivos" aria-expanded="false" aria-label="{e(t["ar_pestana_aria"], quote=True)}">{e(t["ar_boton"])}</button>
  <button type="button" class="sh-pestana cb-pestana" id="cb-pestana" aria-controls="cambios" aria-expanded="false" aria-label="{e(t["cb_pestana_aria"], quote=True)}">{e(t["cb_boton"])}</button>
  <button type="button" class="sh-pestana pr-pestana" id="pr-pestana" aria-controls="pr" aria-expanded="false" aria-label="{e(t["pr_pestana_aria"], quote=True)}">{e(t["pr_boton"])}</button>
  <button type="button" class="sh-pestana pb-pestana" id="pb-pestana" aria-controls="pruebas" aria-expanded="false" aria-label="{e(t["pb_pestana_aria"], quote=True)}">{e(t["pb_boton"])}</button>
  <button type="button" class="sh-pestana ta-pestana" id="ta-pestana" aria-controls="tarea" aria-expanded="false" aria-label="{e(t["ta_pestana_aria"], quote=True)}">{e(t["ta_boton"])}</button>
  </div>
  <aside id="archivos" aria-labelledby="ar-t" hidden>
    <header class="sh-cab">
      <h3 id="ar-t" tabindex="-1">{e(t["ar_titulo"])}</h3>
      <span class="tenue" id="ar-raiz"></span>
      <span class="letra"><button type="button" class="b" id="ar-actualizar">{e(t["ar_actualizar"])}</button>
      <button type="button" class="b" id="ar-plegar" aria-controls="archivos" aria-expanded="true">{e(t["ar_plegar"])}</button></span>
    </header>
    <p class="ayuda">{e(t["ar_ayuda"])}</p>
    <p class="ayuda" id="ar-estado" role="status"></p>
    <ul id="ar-arbol" role="tree" aria-label="{e(t["ar_arbol"], quote=True)}"></ul>
  </aside>
  <aside id="cambios" aria-labelledby="cb-t" hidden data-cargando="{e(t["cb_cargando"], quote=True)}" data-error="{e(t["cb_error"], quote=True)}" data-base="{e(t["cb_base"], quote=True)}" data-commits="{e(t["cb_commits"], quote=True)}" data-sincommits="{e(t["cb_sin_commits"], quote=True)}" data-sincambios="{e(t["cb_sin_cambios"], quote=True)}" data-recortado="{e(t["cb_recortado"], quote=True)}" data-binario="{e(t["cb_binario"], quote=True)}" data-pendiente="{e(t["cb_pendiente"], quote=True)}">
    <header class="sh-cab">
      <h3 id="cb-t" tabindex="-1">{e(t["cb_titulo"])}</h3>
      <span class="tenue" id="cb-info"></span>
      <span class="letra"><button type="button" class="b" id="cb-actualizar">{e(t["cb_actualizar"])}</button>
      <button type="button" class="b" id="cb-plegar" aria-controls="cambios" aria-expanded="true">{e(t["cb_plegar"])}</button></span>
    </header>
    <p class="ayuda">{e(t["cb_ayuda"])}</p>
    <div id="cb-commits"></div>
    <p class="ayuda" id="cb-estado" role="status"></p>
    <ul id="cb-lista" aria-label="{e(t["cb_lista"], quote=True)}"></ul>
    <pre id="cb-diff" hidden></pre>
  </aside>
  <aside id="pr" aria-labelledby="pr-t" hidden data-cargando="{e(t["pr_cargando"], quote=True)}" data-error="{e(t["pr_error"], quote=True)}" data-textos="{e(json.dumps({k: v for k, v in t.items() if k.startswith(("pr_", "ch_"))}, ensure_ascii=False), quote=True)}">
    <header class="sh-cab">
      <h3 id="pr-t" tabindex="-1">{e(t["pr_titulo"])}</h3>
      <span class="letra"><button type="button" class="b" id="pr-actualizar">{e(t["pr_actualizar"])}</button>
      <button type="button" class="b" id="pr-plegar" aria-controls="pr" aria-expanded="true">{e(t["pr_plegar"])}</button></span>
    </header>
    <p class="ayuda">{e(t["pr_ayuda"])}</p>
    <p class="ayuda" id="pr-estado" role="status"></p>
    <p class="pr-vista" role="group"><button type="button" class="b" id="pr-ver-este" aria-pressed="true">{e(t["pr_ver_este"])}</button><button type="button" class="b" id="pr-ver-todos" aria-pressed="false">{e(t["pr_ver_todos"])}</button></p>
    <div id="pr-lista"></div>
    <div id="pr-cab"></div>
    <div id="pr-checks"></div>
    <div id="pr-coment"></div>
  </aside>
  <aside id="pruebas" aria-labelledby="pb-t" hidden data-textos="{e(json.dumps({k: v for k, v in t.items() if k.startswith("pb_")}, ensure_ascii=False), quote=True)}">
    <header class="sh-cab">
      <h3 id="pb-t" tabindex="-1">{e(t["pb_titulo"])}</h3>
      <span class="letra"><button type="button" class="b" id="pb-plegar" aria-controls="pruebas" aria-expanded="true">{e(t["pb_plegar"])}</button></span>
    </header>
    <p class="ayuda">{e(t["pb_ayuda"])}</p>
    <label class="pb-cmd">{e(t["pb_comando"])}<input type="text" id="pb-comando" autocomplete="off" spellcheck="false" maxlength="500"></label>
    <div class="botones pb-botones">
      <button type="button" class="b primario" id="pb-correr">{e(t["pb_correr"])}</button>
      <button type="button" class="b" id="pb-detener" hidden>{e(t["pb_detener"])}</button>
      <button type="button" class="b" id="pb-pasar" hidden>{e(t["pb_pasar"])}</button>
    </div>
    <p class="pb-est" id="pb-est" role="status"></p>
    <p class="ayuda" id="pb-msg" role="alert"></p>
    <pre id="pb-salida"></pre>
  </aside>
  <aside id="tarea" aria-labelledby="ta-t" hidden data-textos="{e(json.dumps({k: v for k, v in t.items() if k.startswith("ta_")}, ensure_ascii=False), quote=True)}">
    <header class="sh-cab">
      <h3 id="ta-t" tabindex="-1">{e(t["ta_titulo"])}</h3>
      <span class="letra"><button type="button" class="b" id="ta-actualizar">{e(t["ta_actualizar"])}</button>
      <button type="button" class="b" id="ta-plegar" aria-controls="tarea" aria-expanded="true">{e(t["ta_plegar"])}</button></span>
    </header>
    <p class="ayuda">{e(t["ta_ayuda"])}</p>
    <p class="ayuda" id="ta-msg" role="status"></p>
    <div id="ta-cab"></div>
    <div id="ta-criterios"></div>
    <div id="ta-extra"></div>
    <div class="botones ta-botones"><button type="button" class="b" id="ta-revisar" hidden>{e(t["ta_revisar"])}</button></div>
  </aside>
  <aside id="shell" aria-labelledby="sh-t" hidden>
    <div id="sh-sep" role="separator" aria-orientation="vertical" aria-controls="shell" tabindex="0" aria-label="{e(t["term_ancho"], quote=True)}" aria-valuemin="320" aria-valuemax="900" aria-valuenow="480" data-texto="{e(t["term_ancho_valor"], quote=True)}" title="{e(t["term_ancho_ayuda"], quote=True)}"></div>
      <header class="sh-cab">
        <h3 id="sh-t" tabindex="-1">{e(t["term_titulo"])}</h3>
        <span class="tenue" id="sh-carpeta" data-plantilla="{e(t["term_carpeta"], quote=True)}"></span>
        <span class="letra"><button type="button" class="b" id="sh-menor" aria-label="{e(t["term_letra_menor"], quote=True)}" title="{e(t["term_letra_menor"], quote=True)}">A−</button><button type="button" class="b" id="sh-mayor" aria-label="{e(t["term_letra_mayor"], quote=True)}" title="{e(t["term_letra_mayor"], quote=True)}">A+</button></span>
        <button type="button" class="b" id="sh-plegar" aria-controls="shell" aria-expanded="true" title="{e(t["term_plegar_ayuda"], quote=True)}">{e(t["term_plegar"])}</button>
      </header>
      <p class="aviso-term">{e(t["term_aviso"])}</p>
      <div id="sh-props" role="group" aria-label="{e(t["term_comandos"], quote=True)}"></div>
      <div class="botones" id="p-barra">
        <button type="button" class="b" id="p-todos">{e(t["term_marcar_todos"])}</button>
        <button type="button" class="b primario" id="p-ejecutar" disabled data-plantilla="{e(t["term_ejecutar_sel"], quote=True)}" data-riesgo="{e(t["term_ejecutar_riesgo"], quote=True)}">{e(t["term_ejecutar_sel"].format(n=0))}</button>
        <button type="button" class="b" id="p-cancelar" hidden>{e(t["term_cancelar"])}</button>
      </div>
      <p class="ayuda">{e(t["term_cola_nota"])}</p>
      <p class="ayuda" id="p-estado" role="status" data-esperando="{e(t["term_esperando"], quote=True)}" data-progreso="{e(t["term_progreso"], quote=True)}" data-fin="{e(t["term_cola_fin"], quote=True)}" data-cancelada="{e(t["term_cola_cancelada"], quote=True)}" data-error="{e(t["term_cola_error"], quote=True)}"></p>
      <pre id="sh-term" tabindex="0" aria-label="{e(t["term_salida"], quote=True)}"></pre>
      <div id="sh-cerrada" hidden>
        <span>{e(t["term_cerrada"])}</span>
        <button type="button" class="b primario" id="sh-abrir">{e(t["term_abrir"])}</button>
      </div>
      <form id="sh-form">
        <input type="text" id="sh-input" autocomplete="off" spellcheck="false" maxlength="4000" aria-label="{e(t["term_entrada"], quote=True)}">
        <button type="submit" class="b primario">{e(t["term_enviar"])}</button>
        <span class="teclas"><span class="tenue">{e(t["term_teclas"])}</span>
          <button type="button" class="b" data-sh-tecla="Enter">Enter</button>
          <button type="button" class="b" data-sh-tecla="C-c">Ctrl+C</button>
          <button type="button" class="b" data-sh-tecla="C-d">Ctrl+D</button>
          <button type="button" class="b" data-sh-tecla="Up">↑</button>
          <button type="button" class="b" data-sh-tecla="Down">↓</button>
        </span>
        <button type="button" class="b peligro" id="sh-cerrar" data-normal="{e(t["term_cerrar"], quote=True)}" data-confirmar="{e(t["term_cerrar_confirmar"], quote=True)}">{e(t["term_cerrar"])}</button>
      </form>
      <p id="sh-error" role="alert" data-generico="{e(t["term_error"], quote=True)}" hidden></p>
  </aside>
</div>
</div>
<dialog id="nuevo" aria-labelledby="nuevo-t">
  <form id="form-nuevo">
    <h2 id="nuevo-t">{e(t["nuevo_titulo"])}</h2>
    <p class="tenue">{e(t["nuevo_nota"])}</p>
    <label id="n-lbl-proyecto" data-otra="{e(t["n_otra_ruta"], quote=True)}">{e(t["proyecto"])}<select id="n-proyecto"></select><span>{e(t["n_proyecto_ayuda"])}</span></label>
    <div id="n-bloque-ruta" hidden>
      <p class="tenue" id="n-sin-carpeta" hidden>{e(t["n_sin_carpeta"])}</p>
      <label>{e(t["n_ruta_label"])}<span class="ruta-fila"><input type="text" id="n-ruta" autocomplete="off" spellcheck="false"><button type="button" class="b" id="n-elegir">{e(t["carpeta_elegir"])}</button></span><span>{e(t["n_ruta_ayuda"])}</span></label>
      <p id="n-aviso-git" class="tenue" role="status" data-vacia="{e(t["n_aviso_git_vacia"], quote=True)}" data-archivos="{e(t["n_aviso_git_archivos"], quote=True)}" hidden></p>
    </div>
    <label>{e(t["tarea_label"])}<select id="n-tarea" disabled></select></label>
    <label>{e(t["issue_label"])}<select id="n-issue" disabled data-ninguno="{e(t["issue_ninguno"], quote=True)}" data-cargando="{e(t["issue_cargando"], quote=True)}"></select><span id="n-issue-ayuda">{e(t["issue_ayuda"])}</span></label>
    <label>{e(t["instruccion"])}<textarea id="n-instr" rows="4"></textarea><span>{e(t["instruccion_ayuda"])}</span></label>
    <div class="par">
      <label>{e(t["motor"])}<select id="n-motor">{op_motor}</select></label>
      <label>{e(t["autonomia"])}<select id="n-autonomia">{op_autonomia}</select></label>
    </div>
    <label class="fila"><input type="checkbox" id="n-forzar"> {e(t["forzar"])}</label>
    <p id="n-error" role="alert" data-generico="{e(t["error_lanzar"], quote=True)}" hidden></p>
    <div class="botones">
      <button type="button" class="b" id="n-cancelar">{e(t["cancelar"])}</button>
      <button type="submit" class="b primario" id="n-lanzar" data-normal="{e(t["lanzar"], quote=True)}" data-ocupado="{e(t["lanzando"], quote=True)}">{e(t["lanzar"])}</button>
    </div>
  </form>
</dialog>
<dialog id="explorar" aria-labelledby="ex-t">
  <h2 id="ex-t" data-normal="{e(t["ruta_titulo"], quote=True)}" data-carpeta="{e(t["ruta_titulo_carpeta"], quote=True)}">{e(t["ruta_titulo"])}</h2>
  <p class="tenue" id="ex-nota" data-normal="{e(t["ruta_nota"], quote=True)}" data-carpeta="{e(t["ruta_nota_carpeta"], quote=True)}">{e(t["ruta_nota"])}</p>
  <p id="ex-ruta"></p>
  <ul id="ex-lista"></ul>
  <p id="ex-error" role="alert" hidden></p>
  <div class="botones">
    <button type="button" class="b" id="ex-cancelar">{e(t["cancelar"])}</button>
    <button type="button" class="b primario" id="ex-usar">{e(t["ruta_usar"])}</button>
  </div>
</dialog>
<dialog id="visor" aria-labelledby="vi-t" data-guardado="{e(t["ar_guardado"], quote=True)}" data-singuardar="{e(t["ar_sin_guardar"], quote=True)}" data-sincambios="{e(t["ar_sin_cambios"], quote=True)}" data-descartar="{e(t["ar_descartar"], quote=True)}" data-binario="{e(t["ar_binario"], quote=True)}" data-grande="{e(t["ar_grande"], quote=True)}" data-error="{e(t["ar_error"], quote=True)}" data-cargando="{e(t["ar_cargando"], quote=True)}" data-vacia="{e(t["ar_vacia"], quote=True)}" data-recortada="{e(t["ar_recortada"], quote=True)}" data-lectura="{e(t["ar_solo_lectura"], quote=True)}">
  <header class="vi-cab">
    <h2 id="vi-t"></h2>
    <span class="tenue" id="vi-leng"></span>
    <span class="tenue" id="vi-estado" role="status"></span>
    <span class="vi-bot">
      <button type="button" class="b" id="vi-recargar" hidden>{e(t["ar_recargar"])}</button>
      <button type="button" class="b primario" id="vi-guardar" hidden>{e(t["ar_guardar"])}</button>
      <button type="button" class="b" id="vi-cerrar">{e(t["ar_cerrar"])}</button>
    </span>
  </header>
  <p id="vi-error" role="alert" hidden></p>
  <div id="vi-cuerpo"></div>
</dialog>
<dialog id="ajustes" aria-labelledby="aj-t">
  <form id="form-ajustes">
    <h2 id="aj-t" data-global="{e(t["config_titulo"], quote=True)}" data-agente="{e(t["ajustes_titulo"], quote=True)}"></h2>
    <div class="aj-cabeza">
      <p class="tenue" id="aj-nota" data-global="{e(t["config_nota"], quote=True)}" data-agente="{e(t["ajustes_nota"], quote=True)}"></p>
      <button type="button" id="aj-ver-detalle" aria-expanded="false" aria-controls="form-ajustes" data-ver="{e(t["ajustes_ver_detalle"], quote=True)}" data-ocultar="{e(t["ajustes_ocultar_detalle"], quote=True)}">{e(t["ajustes_ver_detalle"])}</button>
    </div>
    <div class="pestanas" role="tablist" id="aj-pestanas" aria-label="{e(t["config_tabs"], quote=True)}">
      <button type="button" role="tab" id="tab-agentes" data-pestana="agentes" aria-controls="pan-agentes" aria-selected="true">{e(t["config_tab_agentes"])}</button>
      <button type="button" role="tab" id="tab-proyectos" data-pestana="proyectos" aria-controls="pan-proyectos" aria-selected="false" tabindex="-1">{e(t["config_tab_proyectos"])}</button>
      <button type="button" role="tab" id="tab-tareas" data-pestana="tareas" aria-controls="pan-tareas" aria-selected="false" tabindex="-1">{e(t["config_tab_tareas"])}</button>
      <button type="button" role="tab" id="tab-celular" data-pestana="celular" aria-controls="pan-celular" aria-selected="false" tabindex="-1">{e(t["config_tab_celular"])}</button>
    </div>
    <div role="tabpanel" id="pan-agentes" aria-labelledby="tab-agentes">
    <div class="par">
      <label>{e(t["motor"])}<select id="aj-motor">{op_motor}</select></label>
      <label>{e(t["autonomia"])}<select id="aj-autonomia">{op_autonomia}</select></label>
    </div>
    <p class="tenue aj-det">{e(t["autonomia_ayuda"])}</p>
    <label>{e(t["mic_label"])}<select id="aj-mic"><option value="">{e(t["mic_predeterminado"])}</option></select></label>
    <p class="tenue aj-det" id="aj-mic-ayuda">{e(t["mic_ayuda"])}</p>
    <div class="par">
      <label class="fila"><input type="checkbox" id="aj-voz"> {e(t["voz_activar"])}</label>
      <label class="fila"><input type="checkbox" id="aj-voz-habla"> {e(t["voz_hablar"])}</label>
    </div>
    <label class="fila"><input type="checkbox" id="aj-voz-ver"> {e(t["voz_ver_oido"])}</label>
    <p class="tenue aj-det">{e(t["voz_ayuda"])}</p>
    <div class="par">
      <label>{e(t["relevo"])}<select id="aj-relevo">{op_relevo}</select></label>
      <label>{e(t["historial_label"])}<input type="number" id="aj-historial" min="100" max="50000" step="100"></label>
    </div>
    <p class="tenue aj-det">{e(t["relevo_ayuda"])}</p>
    <p class="tenue aj-det">{e(t["historial_ayuda"])}</p>
    <label class="fila"><input type="checkbox" id="aj-sub"> {e(t["subagentes_permitir"])}</label>
    <label>{e(t["subagentes_cuantos"])}<input type="number" id="aj-submax" min="1" max="20" step="1"></label>
    <div class="par">
      <label>{e(t["limite_semana"])}<input type="number" id="aj-semana" min="0" max="100" step="1"></label>
      <label>{e(t["limite_sesion"])}<input type="number" id="aj-sesion" min="0" max="100" step="1"></label>
    </div>
    <p class="tenue aj-det">{e(t["limites_ayuda"])}</p>
    <p class="tenue aj-det">{e(t["codex_nota"])}</p>
    <label class="fila"><input type="checkbox" id="aj-auto"> {e(t["auto_activar"])}</label>
    <div class="par">
      <label>{e(t["auto_max"])}<input type="number" id="aj-automax" min="1" max="10" step="1"></label>
      <label>{e(t["auto_espera"])}<input type="number" id="aj-autoespera" min="10" max="600" step="1"></label>
    </div>
    <p class="tenue aj-det">{e(t["auto_ayuda"])}</p>
    <section id="aj-reglas-sec" aria-labelledby="aj-reglas-t">
      <h3 id="aj-reglas-t">{e(t["reglas_titulo"])}</h3>
      <label>{e(t["reglas_label"])}<textarea id="aj-reglas" rows="10" spellcheck="false" maxlength="20000"></textarea></label>
      <p class="tenue aj-det">{e(t["reglas_ayuda"])}</p>
      <details id="aj-reglas-base">
        <summary>{e(t["reglas_base"])}</summary>
        <p class="tenue">{e(t["reglas_base_ayuda"])}</p>
        <pre>{e(reglas_base(idioma))}</pre>
      </details>
    </section>
    </div>
    <div role="tabpanel" id="pan-proyectos" aria-labelledby="tab-proyectos" hidden>
      <fieldset>
        <legend>{e(t["carpeta_label"])}</legend>
        <label class="fila"><input type="radio" name="aj-cmodo" value="carpeta"> {e(t["carpeta_modo_carpeta"])}</label>
        <span class="ruta-fila"><input type="text" id="aj-carpeta" autocomplete="off" spellcheck="false" aria-label="{e(t["carpeta_modo_carpeta"], quote=True)}"><button type="button" class="b" id="aj-elegir">{e(t["carpeta_elegir"])}</button></span>
        <p class="tenue" id="aj-c-sugerida" hidden>{e(t["carpeta_sugerida"])}</p>
        <label class="fila"><input type="radio" name="aj-cmodo" value="ninguna"> {e(t["carpeta_modo_ninguna"])}</label>
      </fieldset>
      <p class="tenue aj-det">{e(t["carpeta_ayuda"])}</p>
      <p class="alerta" id="aj-c-aviso" hidden>{e(t["carpeta_no_existe"])}</p>
    </div>
    <div role="tabpanel" id="pan-tareas" aria-labelledby="tab-tareas" hidden>
      <label>{e(t["tope_revision"])}<input type="number" id="aj-tope" min="0" max="99" step="1"></label>
      <p class="tenue aj-det">{e(t["tope_revision_ayuda"])}</p>
      <fieldset id="aj-cola">
        <legend>{e(t["cola_titulo"])}</legend>
        <label>{e(t["cola_max"])}<input type="number" id="aj-cola-max" min="1" max="5" step="1"></label>
        <div id="aj-cola-lista" data-vacio="{e(t["cola_sin_proyectos"], quote=True)}"></div>
      </fieldset>
      <p class="tenue aj-det">{e(t["cola_ayuda"])}</p>
      <label>{e(t["tablero_label"])}<input type="url" id="aj-tablero" autocomplete="off" spellcheck="false" placeholder="https://"></label>
      <p class="tenue aj-det">{e(t["tablero_ayuda"])}</p>
    </div>
    <div role="tabpanel" id="pan-celular" aria-labelledby="tab-celular" hidden>
      <p class="tenue">{e(t["cel_ayuda"])}</p>
      <label for="cel-direccion">{e(t["cel_direccion"])}</label>
      <span class="ruta-fila"><input type="text" id="cel-direccion" autocomplete="off" spellcheck="false" placeholder="mi-mac.mi-red.ts.net"><button type="button" class="b" id="cel-guardar-direccion">{e(t["cel_direccion_guardar"])}</button></span>
      <p class="tenue aj-det">{e(t["cel_direccion_ayuda"])}</p>
      <p class="tenue" id="cel-sin-direccion" hidden>{e(t["cel_sin_direccion"])}</p>
      <p class="alerta" id="cel-aviso" role="alert" hidden></p>
      <p><button type="button" class="b primario" id="cel-ligar">{e(t["cel_ligar"])}</button></p>
      <div id="cel-nuevo" hidden>
        <div id="cel-qr" role="img" aria-label="{e(t["cel_qr"], quote=True)}"></div>
        <p class="tenue" id="cel-caduca" data-texto="{e(t["cel_caduca"], quote=True)}"></p>
        <p><code id="cel-enlace"></code></p>
        <p>{e(t["cel_codigo"])} <code id="cel-codigo"></code></p>
      </div>
      <h3>{e(t["cel_lista"])}</h3>
      <ul id="cel-lista" data-vacio="{e(t["cel_vacio"], quote=True)}" data-quitar="{e(t["cel_quitar"], quote=True)}" data-confirma="{e(t["cel_quitar_confirma"], quote=True)}" data-fila="{e(t["cel_fila"], quote=True)}" data-error="{e(t["cel_error"], quote=True)}"></ul>
    </div>
    <p id="aj-error" role="alert" data-generico="{e(t["error_config"], quote=True)}" data-sinruta="{e(t["carpeta_falta"], quote=True)}" hidden></p>
    <div class="botones">
      <button type="button" class="b" id="aj-cancelar">{e(t["cancelar"])}</button>
      <button type="submit" class="b primario">{e(t["guardar"])}</button>
    </div>
  </form>
</dialog>
<script>{JS}</script>
</body>
</html>"""


class Manejador(BaseHTTPRequestHandler):
    def _enviar(self, codigo, cuerpo="", cabeceras=None, tipo="text/html; charset=utf-8", cache="no-store"):
        datos = cuerpo if isinstance(cuerpo, bytes) else cuerpo.encode("utf-8")
        self.send_response(codigo)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(datos)))
        self.send_header("Cache-Control", cache)
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in (cabeceras or {}).items():
            self.send_header(k, v)
        try:
            self.end_headers()
            self.wfile.write(datos)
        except (BrokenPipeError, ConnectionResetError):
            pass   # el navegador cerró la conexión (cambio de agente o recarga): no es un error

    def _host_local(self):
        return self.headers.get("Host", "") in (f"localhost:{PUERTO}", f"127.0.0.1:{PUERTO}")

    def do_GET(self):
        if not self._host_local():
            return self._enviar(403, "403")
        ruta = self.path.split("?")[0]
        if ruta == "/":
            pedido = self.headers.get("Accept-Language", "")
            orden = [p.split(";")[0].strip().lower()[:2] for p in pedido.split(",")]
            idioma = next((i for i in orden if i in IDIOMAS), IDIOMAS[0])
            return self._enviar(302, "", {"Location": f"/{idioma}/", "Vary": "Accept-Language"})
        if ruta == "/favicon.svg":
            with open(os.path.join(DIR, "static", "favicon.svg"), encoding="utf-8") as f:
                return self._enviar(200, f.read(), tipo="image/svg+xml", cache="max-age=86400")
        if ruta == "/api/salud":
            datos = salud.estado(HOME_AG)
            return self._enviar(200 if datos["ok"] else 503, json.dumps(datos), tipo="application/json; charset=utf-8")
        if ruta == "/api/resumen":
            return self._enviar(200, json.dumps(resumen(), ensure_ascii=False), tipo="application/json; charset=utf-8")
        if ruta == "/api/avisos-app":
            return self._avisos_app()
        partes =[unquote(p) for p in ruta.split("/") if p]
        if partes[:2] == ["api", "config"] and len(partes) <= 3:
            if len(partes) == 2:
                return self._enviar(200, json.dumps(datos_config()))
            if NOMBRE_OK.match(partes[2]) and partes[2] in proyectos_con_estado():
                return self._enviar(200, json.dumps({"config": config.de_agente(partes[2]),
                                                     "vivo": partes[2] in ventanas_vivas()}))
            return self._enviar(404, "404")
        if partes and partes[0] in IDIOMAS:
            idioma, cab = partes[0], {"Content-Language": partes[0]}
            if len(partes) == 1:
                if not ruta.endswith("/"):
                    return self._enviar(301, "", {"Location": f"/{idioma}/"})
                return self._enviar(200, pagina(idioma), cab)
            if partes[1:] == ["lista"]:
                return self._enviar(200, lista(idioma), cab)
            if len(partes) == 3 and partes[1] == "comandos" and NOMBRE_OK.match(partes[2]):
                return self._enviar(200, json.dumps(comandos(idioma, partes[2]), ensure_ascii=False), cab)
            if partes[1:] == ["carpetas"]:
                return self._enviar(200, opciones_proyecto(idioma), cab)
            if len(partes) == 3 and partes[1] == "tareas" and partes[2] in carpetas():
                return self._enviar(200, opciones_tarea(idioma, os.path.join(carpeta(), partes[2])), cab)
            if len(partes) == 3 and NOMBRE_OK.match(partes[2]) and partes[2] in proyectos_con_estado():
                if partes[1] == "agente":
                    return self._enviar(200, ficha(idioma, partes[2]), cab)
                if partes[1] == "terminal":
                    cuerpo, sug = terminal(idioma, partes[2])
                    return self._enviar(200, cuerpo, dict(cab, **{"X-Sugerencia": quote(sug), "X-Propuestos": str(sin_enviar(partes[2]))}))
                if partes[1] == "shell":
                    cuerpo, abierta, libre = shell_html(idioma, partes[2])
                    return self._enviar(200, cuerpo, dict(cab, **{"X-Shell": str(int(abierta)), "X-Shell-Libre": str(int(libre))}))
                if partes[1] == "propuestos":
                    return self._enviar(200, propuestos_html(idioma, partes[2]), cab)
        self._enviar(404, "404")

    def _avisos_app(self):
        """Avisos para la app de escritorio. Exige la cabecera X-Dixi-App: una página web no
        puede añadirla sin una comprobación previa (CORS) que el panel no autoriza."""
        origen = self.headers.get("Origin")
        if self.headers.get("X-Dixi-App") != "1" or (origen and origen not in (f"http://localhost:{PUERTO}", f"http://127.0.0.1:{PUERTO}")):
            return self._enviar(403, "403")
        if "fin=1" in self.path.partition("?")[2].split("&"):
            avisos_app.latido(HOME_AG, False)
            return self._enviar(200, json.dumps({"avisos": []}), tipo="application/json; charset=utf-8")
        avisos_app.latido(HOME_AG)
        return self._enviar(200, json.dumps({"avisos": avisos_app.recoger(HOME_AG)}, ensure_ascii=False),
                            tipo="application/json; charset=utf-8")

    def do_POST(self):
        origen = self.headers.get("Origin")
        permitido = (f"http://localhost:{PUERTO}", f"http://127.0.0.1:{PUERTO}")
        if (not self._host_local() or (origen and origen not in permitido)
                or not secrets.compare_digest(self.headers.get("X-Panel-Token", ""), TOKEN)):
            return self._enviar(403, "403")
        if self.path.startswith("/api/adjunto/"):
            agente = unquote(self.path[len("/api/adjunto/"):])
            if not NOMBRE_OK.match(agente) or agente not in proyectos_con_estado():
                return self._enviar(404, "404")
            try:
                largo = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                return self._enviar(400, "400")
            if largo <= 0 or largo > ADJUNTO_MAX:
                return self._enviar(413, "413")
            ruta = guardar_adjunto(agente, unquote(self.headers.get("X-Nombre", "")), self.rfile.read(largo))
            return self._enviar(200, ruta)
        if self.path == "/api/archivos":
            return self._archivos()
        if self.path == "/api/cambios":
            return self._cambios()
        if self.path == "/api/pr":
            return self._api_json(api_pr)
        if self.path == "/api/pruebas":
            return self._api_json(api_pruebas)
        if self.path == "/api/issues":
            return self._api_json(api_issues)
        if self.path == "/api/tarea":
            return self._api_json(api_tarea)
        if self.path == "/api/apodo":
            return self._api_json(api_apodo)
        if self.path == "/api/celular":
            return self._api_json(api_celular)
        if self.path != "/api/accion":
            return self._enviar(404, "404")
        try:
            largo = int(self.headers.get("Content-Length", "0"))
            if largo > ACCION_MAX:
                return self._enviar(413, "413")
            datos = json.loads(self.rfile.read(largo).decode("utf-8"))
            if not isinstance(datos, dict):
                raise ValueError
        except Exception:
            return self._enviar(400, "400")
        h = self.headers.get("X-Idioma")
        datos["_idioma"] = h if h in IDIOMAS else IDIOMAS[0]
        codigo, mensaje = accion(datos)
        self._enviar(codigo, mensaje)

    def _archivos(self):
        """Pestaña Archivos: listar, leer, crudo (pdf e imagen) y guardar, solo en el worktree del agente."""
        try:
            largo = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self._enviar(400, "400")
        if largo <= 0 or largo > ARCHIVOS_MAX:
            return self._enviar(413, "413")
        try:
            datos = json.loads(self.rfile.read(largo).decode("utf-8"))
            if not isinstance(datos, dict):
                raise ValueError
        except Exception:
            return self._enviar(400, "400")
        agente, op, ruta = datos.get("agente"), datos.get("op"), datos.get("ruta") or ""
        if not isinstance(agente, str) or not NOMBRE_OK.match(agente) or agente not in proyectos_con_estado():
            return self._enviar(404, "404")
        try:
            raiz = json.load(open(config.ruta_estado(agente), encoding="utf-8")).get("worktree") or ""
        except (OSError, ValueError):
            raiz = ""
        if not raiz or not os.path.isdir(raiz):
            return self._enviar(404, "404")
        h = self.headers.get("X-Idioma")
        idioma = h if h in IDIOMAS else IDIOMAS[0]
        if op == "crudo":
            codigo, cuerpo, mime = archivos.crudo(raiz, ruta)
            if codigo == 200:
                return self._enviar(200, cuerpo, tipo=mime)
            return self._enviar(codigo, json.dumps({"mensaje": CAT[idioma]["ar_error"]}), tipo="application/json; charset=utf-8")
        if op == "listar":
            codigo, res = archivos.listar(raiz, ruta)
        elif op == "leer":
            codigo, res = archivos.leer(raiz, ruta)
        elif op == "guardar":
            codigo, res = archivos.guardar(raiz, ruta, datos.get("texto"), datos.get("mtime"))
        else:
            return self._enviar(400, "400")
        if "clave" in res:
            res["mensaje"] = CAT[idioma].get(res["clave"]) or CAT[idioma]["ar_error"]
        return self._enviar(codigo, json.dumps(res, ensure_ascii=False), tipo="application/json; charset=utf-8")

    def _api_json(self, funcion):
        """Petición JSON pequeña ({agente, op, …}) → respuesta JSON de `funcion(datos, idioma)`."""
        try:
            largo = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self._enviar(400, "400")
        if largo <= 0 or largo > 65536:
            return self._enviar(413, "413")
        try:
            datos = json.loads(self.rfile.read(largo).decode("utf-8"))
            if not isinstance(datos, dict):
                raise ValueError
        except Exception:
            return self._enviar(400, "400")
        h = self.headers.get("X-Idioma")
        codigo, res = funcion(datos, h if h in IDIOMAS else IDIOMAS[0])
        return self._enviar(codigo, json.dumps(res, ensure_ascii=False), tipo="application/json; charset=utf-8")

    def _cambios(self):
        """Pestaña Cambios: commits y diff del agente frente a la base, solo lectura."""
        try:
            largo = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self._enviar(400, "400")
        if largo <= 0 or largo > 65536:
            return self._enviar(413, "413")
        try:
            datos = json.loads(self.rfile.read(largo).decode("utf-8"))
            if not isinstance(datos, dict):
                raise ValueError
        except Exception:
            return self._enviar(400, "400")
        h = self.headers.get("X-Idioma")
        codigo, res = api_cambios(datos, h if h in IDIOMAS else IDIOMAS[0])
        return self._enviar(codigo, json.dumps(res, ensure_ascii=False), tipo="application/json; charset=utf-8")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    PUERTO = int(sys.argv[1]) if len(sys.argv) > 1 else int(config.entorno("DIXI_TOWER_PORT", "DIXI_AGENTES_PUERTO", "4310"))
    try:
        servidor = ThreadingHTTPServer(("127.0.0.1", PUERTO), Manejador)
    except OSError as ex:
        salud.registrar(f"no arranca: no se pudo abrir el puerto {PUERTO} ({ex})")
        sys.exit(1)
    log_panel = os.path.join(HOME_AG, "panel.log")
    salud.rotar(log_panel)
    threading.Thread(target=salud.mantener_log, args=(log_panel,), name="rotar-log", daemon=True).start()
    salud.registrar(f"arranca: versión {salud.version()}, puerto {PUERTO}, pid {os.getpid()}, "
                    + ("con servicio que lo relanza" if salud.supervisado() else "sin servicio"))
    if salud.vigilante_activo():
        threading.Thread(target=salud.vigilar, args=(PUERTO,), name="vigilante", daemon=True).start()
    if os.environ.get("DIXI_TOWER_COLA") != "0":
        threading.Thread(target=cola.bucle, name="cola", daemon=True).start()
    if os.environ.get("DIXI_TOWER_MOBILE") != "0":      # puerta móvil: apagada mientras no haya un celular ligado
        threading.Thread(target=puerta.Puerta(HOME_AG, ligero, avisar=salud.registrar, servicios=servicios_movil()).bucle, name="puerta-movil", daemon=True).start()
    cargar_enviados()
    relevo.persistir(os.path.join(HOME_AG, "relevo.json"))
    threading.Thread(target=relevo.bucle, args=(estado_para_relevo, escribir_relevo), name="relevo", daemon=True).start()
    print(f"Panel de la torre en http://localhost:{PUERTO}/  (Ctrl-C para detener)")
    if os.environ.get("DIXI_TOWER_AUTO") != "0":
        threading.Thread(target=auto.bucle, name="auto-continuar", daemon=True).start()
    try:
        servidor.serve_forever()
    except KeyboardInterrupt:
        pass
