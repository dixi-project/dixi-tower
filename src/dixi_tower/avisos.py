"""Avisos al celular con la app cerrada (Web Push), sin servidor de Dixi.

La torre habla directamente con el servicio de avisos del navegador del celular (Apple,
Google, Mozilla o Windows) y se identifica con una clave propia de esta torre (VAPID,
RFC 8292). El aviso va **vacío**: no dice qué agente ni qué texto; el celular, al
recibirlo, muestra un texto fijo y al tocarlo abre la app, que lee el detalle por la red
privada. Por eso no hace falta cifrar nada ni guardar las claves del navegador.

Sin dependencias nuevas: la clave y la firma las hace el `openssl` del sistema. Si no
está, no hay avisos con la app cerrada y el resto sigue igual. Plan: docs/movil.md.
"""
import base64
import json
import os
import shutil
import subprocess
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit

import celular

CLAVE = "avisos-vapid.pem"
CONTACTO = "https://dixi-tower.dixi-project.com/"     # `sub` de la ficha: una URL del proyecto, nunca un correo de la persona
VIGENCIA = 12 * 3600          # segundos que vale cada ficha (el máximo permitido es 24 h)
TTL = 3600                    # segundos que el servicio guarda el aviso si el celular está apagado
PLAZO = 10                    # segundos de espera al hablar con el servicio
ENTRE_AVISOS = 30             # no más de un aviso cada tantos segundos
ENDPOINT_MAX = 2048
# Servicios de avisos de los navegadores. La torre solo hace peticiones a estos nombres: el endpoint
# lo entrega el celular y no debe servir para que la torre llame a otra máquina.
SERVICIOS = ("web.push.apple.com", "fcm.googleapis.com", "updates.push.services.mozilla.com")
SUFIJOS = (".push.apple.com", ".notify.windows.com", ".push.services.mozilla.com")


class Error(Exception):
    def __init__(self, clave):
        super().__init__(clave)
        self.clave = clave


def _b64(datos):
    return base64.urlsafe_b64encode(datos).rstrip(b"=").decode("ascii")


def disponible():
    return shutil.which("openssl") is not None


def _openssl(args, entrada=None):
    programa = shutil.which("openssl")
    if not programa:
        raise Error("sin_openssl")
    try:
        r = subprocess.run([programa] + args, input=entrada, capture_output=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        raise Error("openssl_fallo")
    if r.returncode != 0:
        raise Error("openssl_fallo")
    return r.stdout


def _ruta_clave(home):
    """Ruta de la clave privada de esta torre; la crea la primera vez, con modo 0600."""
    ruta = os.path.join(home, CLAVE)
    if not disponible():
        raise Error("sin_openssl")
    if not os.path.isfile(ruta):
        os.makedirs(home, exist_ok=True)
        pem = _openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout"])
        tmp = ruta + ".tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        try:
            with os.fdopen(fd, "wb") as fh:
                fh.write(pem)
            os.replace(tmp, ruta)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    return ruta


def clave_publica(home):
    """La clave pública (punto sin comprimir, 65 bytes) en base64url: lo que el celular pasa al suscribirse."""
    der = _openssl(["ec", "-in", _ruta_clave(home), "-pubout", "-outform", "DER"])
    punto = der[-65:]
    if len(punto) != 65 or punto[0] != 4:
        raise Error("openssl_fallo")
    return _b64(punto)


def _firma_cruda(der):
    """De la firma ECDSA en DER (dos enteros) a r||s de 32 bytes cada uno, como pide JWT ES256."""
    try:
        if der[0] != 0x30:
            raise ValueError
        i = 2 + (der[1] & 0x7F if der[1] & 0x80 else 0)
        partes = []
        for _ in range(2):
            if der[i] != 0x02:
                raise ValueError
            largo = der[i + 1]
            partes.append(der[i + 2:i + 2 + largo].lstrip(b"\0").rjust(32, b"\0"))
            i += 2 + largo
        if any(len(p) != 32 for p in partes):
            raise ValueError
    except (IndexError, ValueError):
        raise Error("openssl_fallo")
    return partes[0] + partes[1]


def ficha(home, endpoint, ahora=None):
    """La ficha VAPID (JWT ES256) con la que la torre se identifica ante el servicio de `endpoint`."""
    u = urlsplit(endpoint)
    ahora = time.time() if ahora is None else ahora
    cabecera = _b64(json.dumps({"typ": "JWT", "alg": "ES256"}, separators=(",", ":")).encode())
    cuerpo = _b64(json.dumps({"aud": f"{u.scheme}://{u.netloc}", "exp": int(ahora) + VIGENCIA, "sub": CONTACTO}, separators=(",", ":")).encode())
    mensaje = f"{cabecera}.{cuerpo}"
    der = _openssl(["dgst", "-sha256", "-sign", _ruta_clave(home)], entrada=mensaje.encode("ascii"))
    return f"{mensaje}.{_b64(_firma_cruda(der))}"


def endpoint_valido(url):
    """True si `url` es un endpoint https de un servicio de avisos conocido."""
    if not isinstance(url, str) or not 0 < len(url) <= ENDPOINT_MAX or any(c.isspace() or ord(c) < 33 or ord(c) > 126 for c in url):
        return False
    try:
        u = urlsplit(url)
        puerto = u.port
    except ValueError:
        return False
    nombre = (u.hostname or "").lower()
    if u.scheme != "https" or u.username is not None or u.password is not None or puerto not in (None, 443) or len(u.path) < 2:
        return False
    return nombre in SERVICIOS or any(nombre.endswith(s) and len(nombre) > len(s) for s in SUFIJOS)


class _SinRedireccion(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_, **__):
        return None           # un servicio de avisos no redirige; no se sigue a otra máquina


def enviar(home, endpoint, abrir=None):
    """Manda un aviso vacío. Devuelve el código HTTP del servicio (201 si lo aceptó) o 0 si no se pudo."""
    if not endpoint_valido(endpoint):
        return 0
    try:
        autorizacion = f"vapid t={ficha(home, endpoint)}, k={clave_publica(home)}"
    except Error:
        return 0
    peticion = urllib.request.Request(endpoint, method="POST", headers={
        "Authorization": autorizacion, "TTL": str(TTL), "Urgency": "high", "Content-Length": "0"})
    abrir = abrir or urllib.request.build_opener(_SinRedireccion).open
    try:
        with abrir(peticion, timeout=PLAZO) as respuesta:
            return int(respuesta.status)
    except urllib.error.HTTPError as ex:
        return int(ex.code)
    except Exception:
        return 0


class Vigia:
    """Mira la lista de agentes y avisa a los celulares suscritos cuando uno pasa a «te necesita»."""

    def __init__(self, home, agentes, enviar=None, ahora=None):
        self.home, self.agentes = home, agentes
        self.enviar = enviar or globals()["enviar"]
        self.ahora = ahora or time.monotonic
        self.vistos = None            # agentes que ya te necesitaban en el paso anterior
        self.pendiente = False
        self.ultimo = None

    def paso(self):
        try:
            self._paso()
        except Exception:
            pass

    def _paso(self):
        actuales = {a.get("agente") for a in self.agentes() if a.get("viva") and a.get("estado") == "te_necesita"}
        if self.vistos is None:       # al arrancar la torre no se avisa de lo que ya estaba esperando
            self.vistos = actuales
            return
        if actuales - self.vistos:
            self.pendiente = True
        self.vistos = actuales
        if not self.pendiente:
            return
        ahora = self.ahora()
        if self.ultimo is not None and ahora - self.ultimo < ENTRE_AVISOS:
            return
        self.pendiente = False
        suscritos = celular.avisos(self.home)
        if not suscritos:
            return
        self.ultimo = ahora
        for id_, endpoint in suscritos:
            if self.enviar(self.home, endpoint) in (404, 410):      # la suscripción caducó o se dio de baja
                celular.guardar_aviso(self.home, id_, "")
