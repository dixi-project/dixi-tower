"""Puerta móvil: el oyente HTTP por el que entra un celular ligado.

Es un servidor aparte del panel de escritorio: otro puerto (4311), solo rutas bajo /m/,
apagado mientras no haya nada ligado y siempre en la interfaz local. Quien lo publica
hacia el celular es la red privada de la persona (por ejemplo `tailscale serve`), cuyos
nombres de equipo se declaran en `celular_hosts` de la configuración o en
DIXI_TOWER_MOBILE_HOSTS. No comparte rutas ni secretos con el panel: solo conoce las
credenciales de dispositivo de celular.py. Plan completo: docs/movil.md.
"""
import json
import os
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import celular

PUERTO = 4311
API = 1
BASE = "/m/api/v1/"
GALLETA = "dixi_movil"
CUERPO_MAX = 4096
HOST_OK = re.compile(r"^(?=.{1,253}$)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*(:\d{1,5})?$")
# Lo que viaja de cada agente: nada de rutas del disco.
CAMPOS = ("agente", "apodo", "proyecto", "viva", "estado", "titulo", "rama", "motor", "modelo", "edad")


def puerto_configurado():
    try:
        valor = int(os.environ.get("DIXI_TOWER_MOBILE_PORT", ""))
    except ValueError:
        return PUERTO
    return valor if 1024 <= valor <= 65535 else PUERTO


def hosts(home, puerto):
    """Valores de `Host` que la puerta acepta: los locales y los nombres configurados."""
    permitidos = {f"localhost:{puerto}", f"127.0.0.1:{puerto}"}
    extra = os.environ.get("DIXI_TOWER_MOBILE_HOSTS", "").split(",")
    try:
        with open(os.path.join(home, "config.json"), encoding="utf-8") as fh:
            configurados = json.load(fh).get("celular_hosts")
        if isinstance(configurados, list):
            extra += [h for h in configurados if isinstance(h, str)]
    except (OSError, ValueError, AttributeError):
        pass
    for h in extra:
        h = h.strip().lower()
        if h and HOST_OK.match(h):
            permitidos.add(h)
    return permitidos


def crear_manejador(home, agentes, puerto):
    """Manejador de la puerta sobre la carpeta de datos `home`. `agentes` devuelve la lista ligera."""

    class Movil(BaseHTTPRequestHandler):
        server_version = "DixiTower"
        sys_version = ""
        timeout = 30          # una conexión que no termina de enviar no ocupa un hilo para siempre

        def _json(self, codigo, datos, cabeceras=None):
            cuerpo = json.dumps(datos, ensure_ascii=False).encode("utf-8")
            self.send_response(codigo)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(cuerpo)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("X-Content-Type-Options", "nosniff")
            for k, v in (cabeceras or {}).items():
                self.send_header(k, v)
            try:
                self.end_headers()
                self.wfile.write(cuerpo)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def _error(self, codigo, clave):
            return self._json(codigo, {"error": clave})

        def _ruta(self):
            """Ruta bajo la API si la petición puede seguir; si no, ya respondió y devuelve None."""
            self.host = self.headers.get("Host", "").strip().lower()
            if self.host not in hosts(self.home, self.puerto):
                self._error(403, "host")
                return None
            ruta = self.path.split("?")[0]
            if not celular.activa(self.home) or not ruta.startswith(BASE):
                self._error(404, "no_encontrado")
                return None
            return ruta[len(BASE):]

        def _origen_propio(self, obligatorio):
            origen = self.headers.get("Origin")
            if origen is None:
                return not obligatorio
            return origen in (f"https://{self.host}", f"http://{self.host}")

        def _dispositivo(self):
            """(dispositivo, por_cookie). La credencial llega como Bearer (apps) o como cookie (navegador)."""
            autorizacion = self.headers.get("Authorization", "")
            if autorizacion.startswith("Bearer "):
                return celular.autenticar(self.home, autorizacion[7:].strip()), False
            for trozo in self.headers.get("Cookie", "").split(";"):
                nombre, _, valor = trozo.strip().partition("=")
                if nombre == GALLETA:
                    return celular.autenticar(self.home, valor), True
            return None, False

        def _cuerpo(self):
            """El JSON del cuerpo (un objeto), o None tras responder el error."""
            try:
                largo = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                largo = -1
            if largo > CUERPO_MAX:
                self._error(413, "peticion_grande")
                return None
            try:
                datos = json.loads(self.rfile.read(largo).decode("utf-8")) if largo > 0 else None
            except (ValueError, UnicodeDecodeError):
                datos = None
            if not isinstance(datos, dict):
                self._error(400, "peticion")
                return None
            return datos

        def do_GET(self):
            ruta = self._ruta()
            if ruta is None:
                return
            if ruta not in ("agentes", "sesion"):
                return self._error(404, "no_encontrado")
            dispositivo, _ = self._dispositivo()
            if not dispositivo:
                return self._error(401, "sin_credencial")
            if ruta == "sesion":
                return self._json(200, {"api": API, "dispositivo": dispositivo})
            if not celular.permite(dispositivo, "ver"):
                return self._error(403, "sin_permiso")
            try:
                lista = [dict({c: a.get(c) for c in CAMPOS}, te_necesita=bool(a.get("viva")) and a.get("estado") == "te_necesita")
                         for a in self.agentes()]
            except Exception:
                return self._error(500, "interno")
            return self._json(200, {"agentes": lista, "te_necesita": sum(1 for a in lista if a["te_necesita"])})

        def do_POST(self):
            ruta = self._ruta()
            if ruta is None:
                return
            if ruta != "emparejar":
                return self._error(404, "no_encontrado")
            if not self._origen_propio(obligatorio=False):
                return self._error(403, "origen")
            datos = self._cuerpo()
            if datos is None:
                return
            try:
                credencial, dispositivo = celular.canjear(self.home, datos.get("codigo"), datos.get("nombre"))
            except celular.Error as ex:
                celular.registrar(self.home, None, "emparejar_" + ex.clave)
                return self._error(403, ex.clave)
            celular.registrar(self.home, dispositivo, "emparejar")
            if datos.get("portador") is True:      # apps nativas y curl: la guardan ellas
                return self._json(200, {"api": API, "dispositivo": dispositivo, "credencial": credencial})
            galleta = f"{GALLETA}={credencial}; Path=/m/; Max-Age=31536000; HttpOnly; Secure; SameSite=Strict"
            return self._json(200, {"api": API, "dispositivo": dispositivo}, {"Set-Cookie": galleta})

        def _sin_metodo(self):
            if self._ruta() is not None:
                self._error(405, "metodo")

        do_PUT = do_DELETE = do_PATCH = _sin_metodo

        def log_message(self, *args):
            pass

    Movil.home = home
    Movil.agentes = staticmethod(agentes)
    Movil.puerto = puerto
    return Movil


class Puerta:
    """Enciende el oyente cuando hay un celular ligado o un código vigente, y lo apaga cuando no."""

    def __init__(self, home, agentes, puerto=None, avisar=None):
        self.home, self.agentes = home, agentes
        self.puerto = puerto or puerto_configurado()
        self.avisar = avisar or (lambda texto: None)
        self._srv = None
        self._fallo = ""

    def viva(self):
        return self._srv is not None

    def direccion(self):
        return self._srv.server_address if self._srv else ("127.0.0.1", self.puerto)

    def sincronizar(self):
        quiere = celular.activa(self.home)
        if quiere and not self._srv:
            self._encender()
        elif not quiere and self._srv:
            self.apagar()

    def _encender(self):
        try:
            srv = ThreadingHTTPServer(("127.0.0.1", self.puerto), crear_manejador(self.home, self.agentes, self.puerto))
        except OSError as ex:
            if str(ex) != self._fallo:           # una línea por fallo distinto, no una cada dos segundos
                self._fallo = str(ex)
                self.avisar(f"puerta móvil: no se pudo abrir el puerto {self.puerto} ({ex})")
            return
        srv.daemon_threads = True
        self._srv, self._fallo = srv, ""
        threading.Thread(target=srv.serve_forever, name="puerta-movil-http", daemon=True).start()
        self.avisar(f"puerta móvil: encendida en 127.0.0.1:{self.puerto}")

    def apagar(self):
        srv, self._srv = self._srv, None
        if srv:
            srv.shutdown()
            srv.server_close()
            self.avisar("puerta móvil: apagada")

    def bucle(self, intervalo=2):
        while True:
            try:
                self.sincronizar()
            except Exception:
                pass
            time.sleep(intervalo)
