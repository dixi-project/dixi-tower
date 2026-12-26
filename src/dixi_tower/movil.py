"""Página móvil: lo que abre el celular ligado (rutas /m/<idioma>/ de la puerta móvil).

Se renderiza en el servidor con los catálogos `locales/movil.<idioma>.json`. No lleva datos de
agentes ni credenciales: la carcasa es igual para todos y el contenido llega por la API con la
credencial del dispositivo. El código y los estilos van en archivos aparte (static/movil.js y
movil.css) para que la página pueda prohibir todo lo que vaya en línea. No importa el panel.
"""
import html
import json
import os

from mensajes import IDIOMAS

DIR = os.path.dirname(os.path.abspath(__file__))
TECLAS = (("Enter", "tecla_enter"), ("Escape", "tecla_esc"), ("Tab", "tecla_tab"), ("Up", "tecla_arriba"), ("Down", "tecla_abajo"),
          ("1", None), ("2", None), ("3", None))
ESTATICOS = {"app.js": ("movil.js", "text/javascript; charset=utf-8"), "app.css": ("movil.css", "text/css; charset=utf-8"),
             # El service worker vive en /m/sw.js para que su alcance sea /m/ entero (la página de cualquier idioma).
             "sw.js": ("movil-sw.js", "text/javascript; charset=utf-8"),
             "icono-180.png": ("movil-icono-180.png", "image/png"), "icono-192.png": ("movil-icono-192.png", "image/png"),
             "icono-512.png": ("movil-icono-512.png", "image/png")}
MANIFEST = "manifest.webmanifest"
COLOR_FONDO, COLOR_TEMA = "#f4f6fa", "#1f5fc4"
# Sin nada en línea: ni scripts, ni estilos, ni marcos, ni envíos de formulario fuera de la página.
CSP = ("default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; "
       "manifest-src 'self'; worker-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
_cache = {}


def catalogo(idioma):
    if idioma not in _cache:
        with open(os.path.join(DIR, "locales", f"movil.{idioma}.json"), encoding="utf-8") as fh:
            _cache[idioma] = json.load(fh)
    return _cache[idioma]


def estatico(nombre):
    """(contenido, tipo) de un estático de /m/ (código, estilos, service worker o ícono), o None."""
    if nombre not in ESTATICOS:
        return None
    archivo, tipo = ESTATICOS[nombre]
    with open(os.path.join(DIR, "static", archivo), "rb") as fh:
        return fh.read(), tipo


def manifest(idioma):
    """El manifest de la app instalable, en el idioma de la página. No lleva datos de la torre."""
    t = catalogo(idioma)
    iconos = [{"src": f"/m/icono-{lado}.png", "sizes": f"{lado}x{lado}", "type": "image/png", "purpose": "any maskable"} for lado in (192, 512)]
    return json.dumps({"name": t["app_nombre"], "short_name": t["app_corto"], "lang": idioma, "dir": "ltr",
                       "start_url": f"/m/{idioma}/", "scope": "/m/", "display": "standalone",
                       "background_color": COLOR_FONDO, "theme_color": COLOR_TEMA, "icons": iconos}, ensure_ascii=False)


def idioma_de(cabecera):
    """Idioma para /m/ según Accept-Language, o el predeterminado."""
    pedidos = [p.split(";")[0].strip().lower()[:2] for p in (cabecera or "").split(",")]
    return next((i for i in pedidos if i in IDIOMAS), IDIOMAS[0])


def pagina(idioma):
    t = catalogo(idioma)
    e = html.escape
    textos = e(json.dumps(t, ensure_ascii=False), quote=True)
    teclas = "".join(f'<button type="button" data-tecla="{e(tecla, quote=True)}">{e(t[clave]) if clave else e(tecla)}</button>' for tecla, clave in TECLAS)
    idiomas = "".join(f'<a href="/m/{i}/" lang="{i}">{i.upper()}</a>' for i in IDIOMAS if i != idioma)
    return f"""<!doctype html>
<html lang="{idioma}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex, nofollow">
<meta name="color-scheme" content="light dark">
<meta name="referrer" content="no-referrer">
<title>{e(t["titulo"])}</title>
<meta name="theme-color" content="{COLOR_TEMA}">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="{e(t["app_corto"], quote=True)}">
<link rel="manifest" href="/m/{idioma}/{MANIFEST}">
<link rel="apple-touch-icon" href="/m/icono-180.png">
<link rel="stylesheet" href="/m/app.css">
</head>
<body data-textos="{textos}">
<header class="barra">
  <button type="button" id="atras" aria-label="{e(t["volver"], quote=True)}" hidden>‹</button>
  <h1>{e(t["titulo"])}</h1>
  <span id="red" role="status" aria-live="polite">{e(t["conectando"])}</span>
</header>
<p id="aviso" role="alert" hidden></p>
<main>
<section id="pantalla-ligar" aria-labelledby="ligar-t" hidden>
  <h2 id="ligar-t">{e(t["ligar_titulo"])}</h2>
  <p>{e(t["ligar_ayuda"])}</p>
  <form id="form-ligar">
    <label for="codigo">{e(t["ligar_codigo"])}</label>
    <input id="codigo" name="codigo" autocomplete="off" autocapitalize="off" autocorrect="off" spellcheck="false" maxlength="64" required>
    <label for="nombre">{e(t["ligar_nombre"])}</label>
    <input id="nombre" name="nombre" maxlength="40" autocomplete="off">
    <button type="submit" class="primario" id="ligar">{e(t["ligar_boton"])}</button>
  </form>
</section>
<section id="pantalla-agentes" aria-labelledby="agentes-t" hidden>
  <h2 id="agentes-t">{e(t["agentes_titulo"])} <span id="urgen" class="urge" hidden></span></h2>
  <p id="sin-agentes" class="tenue" hidden>{e(t["agentes_vacio"])}</p>
  <ul id="agentes"></ul>
  <div id="caja-avisos" class="avisos" hidden>
    <p id="avisos-estado" class="tenue"></p>
    <button type="button" id="avisos">{e(t["avisos_activar"])}</button>
    <button type="button" id="avisos-probar" hidden>{e(t["avisos_probar"])}</button>
  </div>
</section>
<section id="pantalla-consola" aria-labelledby="agente-nombre" hidden>
  <div class="cabeza"><h2 id="agente-nombre"></h2><span id="agente-estado" class="estado"></span></div>
  <p id="agente-rama" class="tenue"></p>
  <pre id="consola" tabindex="0" aria-label="{e(t["consola_etiqueta"], quote=True)}"></pre>
  <p id="cerrada" class="tenue" hidden>{e(t["consola_cerrada"])}</p>
  <div id="teclas" role="group" aria-label="{e(t["teclas_etiqueta"], quote=True)}">{teclas}</div>
  <form id="form-caja">
    <textarea id="caja" rows="2" maxlength="8000" aria-label="{e(t["caja_etiqueta"], quote=True)}" placeholder="{e(t["caja_placeholder"], quote=True)}"></textarea>
    <button type="submit" class="primario" id="enviar">{e(t["enviar"])}</button>
  </form>
  <div class="acciones">
    <button type="button" id="ver-pr">{e(t["ver_pr"])}</button>
    <button type="button" id="detener" class="peligro">{e(t["detener"])}</button>
    <button type="button" id="reanudar" hidden>{e(t["reanudar"])}</button>
  </div>
</section>
<section id="pantalla-pr" aria-labelledby="pr-t" hidden>
  <h2 id="pr-t">{e(t["pr_titulo"])}</h2>
  <p id="pr-numero" class="tenue"></p>
  <p id="pr-nombre"></p>
  <p id="pr-conflictos" class="urge" hidden>{e(t["pr_conflictos"])}</p>
  <ul id="pr-checks"></ul>
  <p id="pr-vacio" class="tenue" hidden>{e(t["pr_vacio"])}</p>
</section>
</main>
<footer><nav aria-label="{e(t["idioma"], quote=True)}">{idiomas}</nav></footer>
<script src="/m/app.js" defer></script>
</body>
</html>
"""
