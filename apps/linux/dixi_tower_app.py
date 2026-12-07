#!/usr/bin/env python3
"""Dixi Tower para Linux: ventana GTK + WebKitGTK que abre el panel local.

App «ligera»: usa Python 3, tmux y git del sistema y el comando `dixi-tower`
instalado aparte (uv o pipx). Al abrir:

  - falta `dixi-tower`      → asistente de primer uso (ofrece instalarlo y muestra
                               `dixi-tower doctor`);
  - el panel no responde    → `dixi-tower servicio instalar` y espera a /api/salud
                               con tope;
  - el panel responde       → ventana con el panel.

Cerrar la ventana no detiene el panel: es un servicio de usuario de systemd.

La lógica de arriba no importa GTK (se prueba en tests/app-linux.sh); la parte
gráfica vive en `_gui()` y solo carga `gi` al abrir la ventana.

  dixi-tower-app            abre la app
  dixi-tower-app --paso     imprime el paso decidido (asistente|arrancar|ventana)
"""
import json
import os
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

PANEL = "http://localhost:4310/"
ORIGENES_PANEL = {("http", "localhost", 4310), ("http", "127.0.0.1", 4310)}
IDIOMAS = ("es", "en")
RESPALDO = "en"
TOPE_ARRANQUE = 45          # segundos esperando a /api/salud tras instalar el servicio
APP_ID = "com.dixiproject.DixiTower"
AQUI = os.path.dirname(os.path.abspath(__file__))
LOCALES = os.path.join(AQUI, "locales")


# ---------------------------------------------------------------- lógica pura

def carpetas_extra(home=None):
    """Carpetas donde suele quedar `dixi-tower` y que una app gráfica no hereda en su PATH."""
    home = home or os.path.expanduser("~")
    return [os.path.join(home, ".local", "bin"), "/usr/local/bin", "/usr/bin"]


def _buscar(nombre, path, carpetas):
    vistas = []
    for d in (path or "").split(os.pathsep) + list(carpetas):
        if d and d not in vistas:
            vistas.append(d)
            ruta = os.path.join(d, nombre)
            if os.path.isfile(ruta) and os.access(ruta, os.X_OK):
                return ruta
    return None


def buscar_dixi_tower(path=None, home=None):
    """Ruta del ejecutable `dixi-tower` (PATH primero, luego las carpetas habituales) o None."""
    path = os.environ.get("PATH", "") if path is None else path
    return _buscar("dixi-tower", path, carpetas_extra(home))


def decidir_paso(ejecutable, responde):
    if not ejecutable:
        return "asistente"
    return "ventana" if responde else "arrancar"


def panel_responde(url=PANEL, timeout=2):
    """True si GET {url}api/salud contesta JSON con ok: true. Sin proxies: es localhost."""
    abridor = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with abridor.open(urllib.parse.urljoin(url, "api/salud"), timeout=timeout) as r:
            if r.status != 200:
                return False
            return json.loads(r.read().decode("utf-8")).get("ok") is True
    except (OSError, ValueError, AttributeError):
        return False


def esperar_panel(sonda, tope=TOPE_ARRANQUE, intervalo=1.0, reloj=time.monotonic, dormir=time.sleep):
    """Llama a `sonda()` hasta que devuelva True o pase `tope` segundos."""
    fin = reloj() + tope
    while True:
        if sonda():
            return True
        if reloj() >= fin:
            return False
        dormir(intervalo)


def es_externo(uri):
    """True si el enlace sale del panel y debe abrirse en el navegador del sistema."""
    p = urllib.parse.urlsplit(uri or "")
    if p.scheme in ("", "about", "data", "blob"):
        return False
    if p.scheme in ("http", "https"):
        puerto = p.port or (443 if p.scheme == "https" else 80)
        return (p.scheme, (p.hostname or "").lower(), puerto) not in ORIGENES_PANEL
    return True


def orden_instalacion(buscar=None):
    """Orden para instalar `dixi-tower`: uv si está, si no pipx; None si no hay ninguno."""
    if buscar is None:
        home = os.path.expanduser("~")
        extra = carpetas_extra(home) + [os.path.join(home, ".cargo", "bin")]
        buscar = lambda n: _buscar(n, os.environ.get("PATH", ""), extra)
    uv = buscar("uv")
    if uv:
        return [uv, "tool", "install", "dixi-tower"]
    pipx = buscar("pipx")
    if pipx:
        return [pipx, "install", "dixi-tower"]
    return None


def idioma(env=None):
    """'es' o 'en' según DIXI_TOWER_LANG, LC_ALL, LC_MESSAGES y LANG; respaldo inglés."""
    env = os.environ if env is None else env
    for var in ("DIXI_TOWER_LANG", "LC_ALL", "LC_MESSAGES", "LANG"):
        valor = (env.get(var) or "").strip()
        if valor:
            codigo = valor.split(".")[0].split("_")[0].split("-")[0].lower()
            return codigo if codigo in IDIOMAS else RESPALDO
    return RESPALDO


def textos(lang):
    """Catálogo del idioma, con respaldo por clave al inglés."""
    def leer(c):
        try:
            with open(os.path.join(LOCALES, c + ".json"), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}
    base = leer(RESPALDO)
    if lang != RESPALDO:
        base.update({k: v for k, v in leer(lang).items() if v})
    return base


def entorno(home=None):
    """Entorno para los procesos hijos, con las carpetas habituales añadidas al PATH."""
    env = dict(os.environ)
    partes = env.get("PATH", "").split(os.pathsep)
    env["PATH"] = os.pathsep.join([p for p in partes if p] + [d for d in carpetas_extra(home) if d not in partes])
    return env


def url_panel():
    return os.environ.get("DIXI_TOWER_APP_PANEL") or PANEL


def paso_actual():
    return decidir_paso(buscar_dixi_tower(), panel_responde(url_panel()))


def ejecutar(orden, timeout=600):
    """(código, salida combinada) de una orden; nunca lanza."""
    try:
        r = subprocess.run(orden, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                           timeout=timeout, env=entorno())
        return r.returncode, r.stdout
    except (OSError, subprocess.SubprocessError) as e:
        return 1, str(e)


# ---------------------------------------------------------------- interfaz GTK

def _gui(t):
    import gi
    gi.require_version("Gtk", "3.0")
    try:
        gi.require_version("WebKit2", "4.1")
    except ValueError:
        gi.require_version("WebKit2", "4.0")
    from gi.repository import Gio, GLib, Gtk, WebKit2
    # Mismo nombre en X11 (WM_CLASS) y Wayland (app_id) que StartupWMClass del .desktop.
    GLib.set_prgname(APP_ID)

    class Ventana(Gtk.ApplicationWindow):
        def __init__(self, app):
            super().__init__(application=app, title=t["app_nombre"])
            self.set_default_size(1280, 820)
            self.set_icon_name("dixi-tower")
            self.pila = Gtk.Stack()
            self.add(self.pila)
            self._espera()
            self._asistente()
            self.web = None
            self.show_all()

        # Páginas
        def _espera(self):
            caja = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, valign=Gtk.Align.CENTER)
            self.spinner = Gtk.Spinner()
            self.spinner.start()
            self.estado = Gtk.Label(label=t["comprobando"])
            caja.pack_start(self.spinner, False, False, 0)
            caja.pack_start(self.estado, False, False, 0)
            self.pila.add_named(caja, "espera")

        def _asistente(self):
            caja = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin=24)
            self.titulo = Gtk.Label(xalign=0)
            self.mensaje = Gtk.Label(xalign=0, wrap=True, selectable=True)
            self.salida = Gtk.TextView(editable=False, monospace=True, wrap_mode=Gtk.WrapMode.WORD_CHAR)
            desliza = Gtk.ScrolledWindow(vexpand=True)
            desliza.add(self.salida)
            botones = Gtk.Box(spacing=8, halign=Gtk.Align.END)
            self.b_instalar = Gtk.Button(label=t["instalar"])
            self.b_instalar.connect("clicked", lambda *_: self._instalar())
            b_reintentar = Gtk.Button(label=t["reintentar"])
            b_reintentar.connect("clicked", lambda *_: self.comprobar())
            b_cerrar = Gtk.Button(label=t["cerrar"])
            b_cerrar.connect("clicked", lambda *_: self.close())
            for b in (self.b_instalar, b_reintentar, b_cerrar):
                botones.pack_start(b, False, False, 0)
            for w, expande in ((self.titulo, False), (self.mensaje, False), (Gtk.Label(label=t["doctor_titulo"], xalign=0), False),
                               (desliza, True), (botones, False)):
                caja.pack_start(w, expande, expande, 0)
            self.pila.add_named(caja, "asistente")

        def _web(self):
            if self.web is None:
                self.web = WebKit2.WebView()
                self.web.connect("decide-policy", self._politica)
                self.web.connect("permission-request", self._permiso)
                self.pila.add_named(self.web, "web")
                self.web.show()
            return self.web

        # Flujo
        def esperando(self, texto):
            self.estado.set_text(texto)
            self.pila.set_visible_child_name("espera")

        def en_hilo(self, trabajo, luego):
            def correr():
                r = trabajo()
                GLib.idle_add(lambda: luego(r) and False)
            threading.Thread(target=correr, daemon=True).start()

        def comprobar(self):
            self.esperando(t["comprobando"])
            self.en_hilo(paso_actual, self._segun_paso)

        def _segun_paso(self, paso):
            if paso == "ventana":
                self._web().load_uri(url_panel())
                self.pila.set_visible_child_name("web")
            elif paso == "arrancar":
                self.esperando(t["arrancando"])
                self.en_hilo(self._arrancar, self._tras_arrancar)
            else:
                self.mostrar_asistente(t["falta_titulo"], self._texto_falta(), "")

        def _arrancar(self):
            codigo, salida = ejecutar([buscar_dixi_tower(), "servicio", "instalar"], timeout=120)
            listo = esperar_panel(lambda: panel_responde(url_panel()), tope=TOPE_ARRANQUE)
            return listo, salida

        def _tras_arrancar(self, r):
            listo, salida = r
            if listo:
                return self._segun_paso("ventana")
            self.esperando(t["diagnosticando"])
            self.en_hilo(lambda: ejecutar([buscar_dixi_tower(), "doctor"], timeout=60)[1],
                         lambda doctor: self.mostrar_asistente(
                             t["no_arranca_titulo"], t["no_arranca_texto"].format(segundos=TOPE_ARRANQUE),
                             (salida.strip() + "\n\n" + doctor).strip()))

        def _texto_falta(self):
            orden = orden_instalacion()
            if orden:
                return t["falta_texto"] + "\n\n" + t["instalar_con"].format(orden=" ".join([os.path.basename(orden[0])] + orden[1:]))
            return t["falta_texto"] + "\n\n" + t["sin_instalador"]

        def mostrar_asistente(self, titulo, mensaje, salida):
            self.titulo.set_markup("<b><big>%s</big></b>" % GLib.markup_escape_text(titulo))
            self.mensaje.set_text(mensaje)
            self.salida.get_buffer().set_text(salida or t["sin_diagnostico"])
            self.b_instalar.set_visible(not buscar_dixi_tower() and orden_instalacion() is not None)
            self.pila.set_visible_child_name("asistente")

        def _instalar(self):
            orden = orden_instalacion()
            if not orden:
                return
            self.esperando(t["instalando"])
            self.en_hilo(lambda: ejecutar(orden), self._tras_instalar)

        def _tras_instalar(self, r):
            codigo, salida = r
            if codigo == 0 and buscar_dixi_tower():
                return self.comprobar()
            self.mostrar_asistente(t["instalacion_fallo_titulo"], t["instalacion_fallo_texto"], salida)

        # WebView
        def _politica(self, vista, decision, tipo):
            T = WebKit2.PolicyDecisionType
            if tipo in (T.NAVIGATION_ACTION, T.NEW_WINDOW_ACTION):
                uri = decision.get_navigation_action().get_request().get_uri()
                if es_externo(uri) or tipo == T.NEW_WINDOW_ACTION:
                    if es_externo(uri):
                        Gio.AppInfo.launch_default_for_uri(uri, None)
                    else:
                        vista.load_uri(uri)
                    decision.ignore()
                    return True
            return False

        def _permiso(self, vista, peticion):
            # Micrófono y avisos solo para el propio panel.
            if not es_externo(vista.get_uri() or ""):
                peticion.allow()
            else:
                peticion.deny()
            return True

    class App(Gtk.Application):
        def __init__(self):
            super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.FLAGS_NONE)
            self.ventana = None

        def do_activate(self):
            # Una sola instancia: abrir la app de nuevo trae la ventana al frente.
            if self.ventana is None:
                self.ventana = Ventana(self)
                self.ventana.comprobar()
            self.ventana.present()

    return App().run([sys.argv[0]])


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    t = textos(idioma())
    if "--paso" in argv:
        print(paso_actual())
        return 0
    if "--help" in argv or "-h" in argv:
        print(t["ayuda"])
        return 0
    try:
        return _gui(t)
    except (ImportError, ValueError) as e:
        print(t["falta_gtk"].format(error=e), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
