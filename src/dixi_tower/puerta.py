"""Puerta móvil: el oyente HTTP por el que entra un celular ligado.

Es un servidor aparte del panel de escritorio: otro puerto (4311), solo rutas bajo /m/
(la API en /m/api/v1/ y la página móvil en /m/<idioma>/, que arma movil.py, con su
manifest, su service worker y sus íconos),
apagado mientras no haya nada ligado y siempre en la interfaz local. Quien lo publica
hacia el celular es la red privada de la persona (por ejemplo `tailscale serve`), cuyos
nombres de equipo se declaran en `celular_hosts` de la configuración o en
DIXI_TOWER_MOBILE_HOSTS. No comparte rutas ni secretos con el panel: solo conoce las
credenciales de dispositivo de celular.py. Plan completo: docs/movil.md.
"""
import hashlib
import json
import os
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

import avisos
import celular
import movil

PUERTO = 4311
API = 1
BASE = "/m/api/v1/"
GALLETA = "dixi_movil"
CUERPO_MAX = 4096
CUERPO_TEXTO_MAX = 65536      # 8000 caracteres en UTF-8 (o escapados como \uXXXX), con margen
TEXTO_MAX = 8000
ESPERA_MAX = 25               # segundos que la consola espera un cambio (sondeo largo)
ESPERAS_A_LA_VEZ = 8          # sondeos largos simultáneos; los demás responden al momento
NOMBRE_OK = re.compile(r"^[\w.@-]{1,120}$")   # agente: <proyecto> o <proyecto>@N
# Lo que cada escritura exige y lo que le llega al panel. Nunca se pasan claves del cuerpo del celular.
ESCRITURAS = {"texto": "escribir", "tecla": "escribir", "detener": "controlar", "reanudar": "controlar"}
ERROR_DE_ACCION = {400: "peticion", 404: "agente_sin_ventana", 409: "conflicto"}
_esperas = threading.BoundedSemaphore(ESPERAS_A_LA_VEZ)
HOST_OK = celular.HOST_OK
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


def crear_manejador(home, agentes, puerto, servicios=None):
    """Manejador de la puerta sobre la carpeta de datos `home`. `agentes` devuelve la lista ligera y
    `servicios` las funciones del panel para un agente: ficha, consola, accion y pr."""

    class Movil(BaseHTTPRequestHandler):
        server_version = "DixiTower"
        sys_version = ""
        timeout = 30          # una conexión que no termina de enviar no ocupa un hilo para siempre

        def _json(self, codigo, datos, cabeceras=None):
            return self._enviar(codigo, json.dumps(datos, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8", cabeceras)

        def _enviar(self, codigo, cuerpo, tipo, cabeceras=None):
            self.send_response(codigo)
            self.send_header("Content-Type", tipo)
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

        def _camino(self):
            """Ruta pedida si el Host vale y la puerta está encendida; si no, ya respondió y devuelve None."""
            self.host = self.headers.get("Host", "").strip().lower()
            if self.host not in hosts(self.home, self.puerto):
                self._error(403, "host")
                return None
            url = urlsplit(self.path)
            self.consulta = parse_qs(url.query)
            if not celular.activa(self.home):
                self._error(404, "no_encontrado")
                return None
            return url.path

        def _ruta(self):
            """Ruta bajo la API si la petición puede seguir; si no, ya respondió y devuelve None."""
            camino = self._camino()
            if camino is None:
                return None
            if not camino.startswith(BASE):
                self._error(404, "no_encontrado")
                return None
            return camino[len(BASE):]

        def _origen_propio(self, obligatorio):
            """El Origin es uno de los nombres permitidos. El proxy de la red privada puede entregar el Host
            local y el Origin público, así que se compara con todos los nombres de la puerta, no solo con Host."""
            origen = self.headers.get("Origin")
            if origen is None:
                return not obligatorio
            esquema, _, nombre = origen.partition("://")
            return esquema in ("https", "http") and nombre.lower() in hosts(self.home, self.puerto)

        def _pagina(self, camino):
            """La página móvil y sus dos estáticos. Sin credencial y sin datos: lo demás llega por la API."""
            if camino == "/m/":
                destino = f"/m/{movil.idioma_de(self.headers.get('Accept-Language'))}/"
                return self._enviar(302, b"", "text/plain; charset=utf-8", {"Location": destino, "Vary": "Accept-Language"})
            nombre = camino[3:] if camino.startswith("/m/") else ""
            if nombre in movil.IDIOMAS:
                return self._enviar(301, b"", "text/plain; charset=utf-8", {"Location": f"/m/{nombre}/"})
            try:
                idioma, _, resto = nombre.partition("/")
                if idioma in movil.IDIOMAS and resto == movil.MANIFEST:
                    return self._enviar(200, movil.manifest(idioma).encode("utf-8"), "application/manifest+json; charset=utf-8")
                if nombre.endswith("/") and nombre[:-1] in movil.IDIOMAS:
                    cuerpo = movil.pagina(nombre[:-1]).encode("utf-8")
                    return self._enviar(200, cuerpo, "text/html; charset=utf-8",
                                        {"Content-Language": nombre[:-1], "Content-Security-Policy": movil.CSP})
                archivo = movil.estatico(nombre)
            except (OSError, ValueError, KeyError):
                return self._error(500, "interno")
            if archivo:
                return self._enviar(200, archivo[0], archivo[1])
            return self._error(404, "no_encontrado")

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

        def _cuerpo(self, maximo=CUERPO_MAX, opcional=False):
            """El JSON del cuerpo (un objeto), o None tras responder el error."""
            try:
                largo = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                largo = -1
            if largo > maximo:
                self._error(413, "peticion_grande")
                return None
            if largo == 0 and opcional:
                return {}
            try:
                datos = json.loads(self.rfile.read(largo).decode("utf-8")) if largo > 0 else None
            except (ValueError, UnicodeDecodeError):
                datos = None
            if not isinstance(datos, dict):
                self._error(400, "peticion")
                return None
            return datos

        def _agente(self, ruta):
            """De `agentes/<n>[/<parte>]` saca (agente, parte) si el agente existe. Si no, responde y devuelve None."""
            trozos = ruta.split("/")
            if len(trozos) not in (2, 3) or trozos[0] != "agentes":
                self._error(404, "no_encontrado")
                return None
            nombre = unquote(trozos[1])
            try:
                existe = NOMBRE_OK.match(nombre) and any(a.get("agente") == nombre for a in self.agentes())
            except Exception:
                existe = False
            if not existe:
                self._error(404, "agente_desconocido")
                return None
            return nombre, (trozos[2] if len(trozos) == 3 else "")

        def _servicio(self, nombre):
            funcion = (self.servicios or {}).get(nombre)
            if not funcion:
                self._error(503, "no_disponible")
            return funcion

        def _consola(self, agente):
            leer = self._servicio("consola")
            if not leer:
                return
            def foto():
                texto = leer(agente)
                if texto is None:
                    return "", "", False
                return texto, hashlib.sha256(texto.encode("utf-8")).hexdigest()[:16], True
            desde = (self.consulta.get("desde") or [""])[0]
            try:
                espera = min(max(float((self.consulta.get("espera") or ["0"])[0]), 0), ESPERA_MAX)
            except ValueError:
                espera = 0
            try:
                texto, marca, viva = foto()
                if desde and marca == desde and espera and _esperas.acquire(blocking=False):
                    try:
                        limite = time.monotonic() + espera
                        while marca == desde and time.monotonic() < limite:
                            time.sleep(0.5)
                            texto, marca, viva = foto()
                    finally:
                        _esperas.release()
            except Exception:
                return self._error(500, "interno")
            if desde and marca == desde:
                self.send_response(304)
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", "0")
                try:
                    self.end_headers()
                except (BrokenPipeError, ConnectionResetError):
                    pass
                return
            return self._json(200, {"texto": texto, "marca": marca, "viva": viva})

        def do_GET(self):
            camino = self._camino()
            if camino is None:
                return
            if not camino.startswith(BASE):
                return self._pagina(camino)
            ruta = camino[len(BASE):]
            if ruta not in ("agentes", "sesion", "avisos") and not ruta.startswith("agentes/"):
                return self._error(404, "no_encontrado")
            dispositivo, _ = self._dispositivo()
            if not dispositivo:
                return self._error(401, "sin_credencial")
            if ruta == "sesion":
                return self._json(200, {"api": API, "dispositivo": dispositivo})
            if ruta == "avisos":
                if not celular.permite(dispositivo, "ver"):
                    return self._error(403, "sin_permiso")
                try:
                    clave = avisos.clave_publica(self.home)
                except avisos.Error:
                    clave = ""
                return self._json(200, {"disponible": bool(clave), "clave": clave, "suscrito": bool(clave) and dispositivo.get("avisos") is True})
            if ruta == "agentes":
                if not celular.permite(dispositivo, "ver"):
                    return self._error(403, "sin_permiso")
                try:
                    lista = [dict({c: a.get(c) for c in CAMPOS}, te_necesita=bool(a.get("viva")) and a.get("estado") == "te_necesita")
                             for a in self.agentes()]
                except Exception:
                    return self._error(500, "interno")
                return self._json(200, {"agentes": lista, "te_necesita": sum(1 for a in lista if a["te_necesita"])})
            pedido = self._agente(ruta)
            if pedido is None:
                return
            agente, parte = pedido
            if parte not in ("", "consola", "pr"):
                return self._error(404, "no_encontrado")
            if not celular.permite(dispositivo, "pr" if parte == "pr" else "ver"):
                return self._error(403, "sin_permiso")
            if parte == "consola":
                return self._consola(agente)
            funcion = self._servicio("pr" if parte == "pr" else "ficha")
            if not funcion:
                return
            try:
                if parte == "pr":
                    codigo, res = funcion(agente)
                    if codigo != 200:
                        return self._error(codigo if codigo in (502, 503) else 502, res.get("clave") or "pr_error")
                    return self._json(200, {"pr": res.get("pr")})
                datos = funcion(agente)
            except Exception:
                return self._error(500, "interno")
            if not isinstance(datos, dict):
                return self._error(404, "agente_desconocido")
            return self._json(200, {"agente": {k: v for k, v in datos.items() if k != "worktree"}})

        def _emparejar(self):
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

        def _avisos(self, orden):
            """Alta, baja y prueba de los avisos de este dispositivo. Solo se guarda el endpoint: el aviso va vacío."""
            dispositivo, por_cookie = self._dispositivo()
            if not dispositivo:
                return self._error(401, "sin_credencial")
            if not self._origen_propio(obligatorio=por_cookie):
                return self._error(403, "origen")
            if not celular.permite(dispositivo, "ver"):
                return self._error(403, "sin_permiso")
            datos = self._cuerpo(opcional=orden != "suscribir")
            if datos is None:
                return
            id_ = dispositivo["id"]
            if orden == "suscribir":
                if not avisos.disponible():
                    return self._error(503, "avisos_sin_openssl")
                endpoint = datos.get("endpoint")
                if not avisos.endpoint_valido(endpoint):
                    return self._error(400, "aviso_invalido")
                celular.guardar_aviso(self.home, id_, endpoint)
            elif orden == "quitar":
                celular.guardar_aviso(self.home, id_, "")
            else:
                endpoint = dict(celular.avisos(self.home)).get(id_)
                if not endpoint:
                    return self._error(409, "sin_avisos")
                manda = (self.servicios or {}).get("aviso") or avisos.enviar
                try:
                    codigo = manda(self.home, endpoint)
                except Exception:
                    codigo = 0
                if codigo in (404, 410):
                    celular.guardar_aviso(self.home, id_, "")
                if not 200 <= codigo < 300:
                    return self._error(502, "aviso_fallo")
            celular.registrar(self.home, dispositivo, "avisos_" + orden)
            return self._json(200, {"ok": True})

        def do_POST(self):
            ruta = self._ruta()
            if ruta is None:
                return
            if ruta == "emparejar":
                return self._emparejar()
            if ruta in ("avisos/suscribir", "avisos/quitar", "avisos/probar"):
                return self._avisos(ruta[7:])
            trozos = ruta.split("/")
            if len(trozos) != 3 or trozos[0] != "agentes" or trozos[2] not in ESCRITURAS:
                return self._error(404, "no_encontrado")
            dispositivo, por_cookie = self._dispositivo()
            if not dispositivo:
                return self._error(401, "sin_credencial")
            if not self._origen_propio(obligatorio=por_cookie):   # la cookie la manda el navegador solo: exige Origin
                return self._error(403, "origen")
            orden = trozos[2]
            if not celular.permite(dispositivo, ESCRITURAS[orden]):
                return self._error(403, "sin_permiso")
            pedido = self._agente(ruta)
            if pedido is None:
                return
            agente = pedido[0]
            datos = self._cuerpo(CUERPO_TEXTO_MAX, opcional=orden in ("detener", "reanudar"))
            if datos is None:
                return
            if orden == "texto":
                texto = datos.get("texto")
                if not isinstance(texto, str) or not texto.strip() or len(texto) > TEXTO_MAX:
                    return self._error(400, "peticion")
                peticion = {"proyecto": agente, "texto": texto}
            elif orden == "tecla":
                tecla = datos.get("tecla")
                if not isinstance(tecla, str) or not 0 < len(tecla) <= 16:
                    return self._error(400, "peticion")
                peticion = {"proyecto": agente, "tecla": tecla}
            else:
                peticion = {"proyecto": agente, orden: True}
            ejecutar = self._servicio("accion")
            if not ejecutar:
                return
            try:
                codigo, mensaje = ejecutar(peticion)
            except Exception:
                return self._error(500, "interno")
            if codigo != 200:
                error = {"error": ERROR_DE_ACCION.get(codigo, "interno")}
                if codigo == 409:
                    error["detalle"] = str(mensaje)[:400]
                return self._json(codigo if codigo in ERROR_DE_ACCION else 500, error)
            celular.registrar(self.home, dispositivo, orden, agente)
            return self._json(200, {"ok": True})

        def _sin_metodo(self):
            if self._ruta() is not None:
                self._error(405, "metodo")

        do_PUT = do_DELETE = do_PATCH = _sin_metodo

        def log_message(self, *args):
            pass

    Movil.home = home
    Movil.agentes = staticmethod(agentes)
    Movil.puerto = puerto
    Movil.servicios = servicios
    return Movil


class Puerta:
    """Enciende el oyente cuando hay un celular ligado o un código vigente, y lo apaga cuando no."""

    def __init__(self, home, agentes, puerto=None, avisar=None, servicios=None):
        self.home, self.agentes, self.servicios = home, agentes, servicios
        self.puerto = puerto or puerto_configurado()
        self.avisar = avisar or (lambda texto: None)
        self._srv = None
        self._fallo = ""
        self.vigia = avisos.Vigia(home, agentes, enviar=(servicios or {}).get("aviso"))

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
            srv = ThreadingHTTPServer(("127.0.0.1", self.puerto), crear_manejador(self.home, self.agentes, self.puerto, self.servicios))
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
                if self._srv:                # con la puerta apagada no hay celulares a quien avisar
                    self.vigia.paso()
            except Exception:
                pass
            time.sleep(intervalo)
