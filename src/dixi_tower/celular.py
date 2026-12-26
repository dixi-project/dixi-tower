"""Celulares ligados a esta torre: código de emparejamiento, credenciales y permisos.

El celular es un control remoto: no corre agentes. Se liga con un código de un solo uso
que se crea en el ordenador y se canjea por una credencial propia del dispositivo. En
disco (`<datos>/dispositivos.json`, modo 0600) solo queda el SHA-256 del código y de cada
credencial. La credencial no tiene relación con el token de página del panel de escritorio.

Las rutas HTTP viven en puerta.py. Plan completo: docs/movil.md.

Como programa, para el lanzador:
  celular.py ligar | lista | quitar <id>        (pair | list | remove)
  celular.py direccion [<nombre>|ninguna]       (address)   nombre público de la puerta móvil
  celular.py red                                (network)   qué falta para publicarla en la red privada
  celular.py avisos                             (notifications)  si esta torre puede avisar con la app cerrada
"""
import fcntl
import hashlib
import hmac
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata

ARCHIVO = "dispositivos.json"
REGISTRO = "celular.log"
VIGENCIA_CODIGO = 300        # segundos que vale el código de emparejamiento
INTENTOS = 5                 # códigos equivocados antes de anularlo
MAX_DISPOSITIVOS = 10
MAX_REGISTRO = 1_000_000     # bytes; al pasarlo, el registro rota a celular.log.1
# Integrar un PR despliega a producción: apagado salvo que la persona lo active por dispositivo.
# No hay permiso para la pestaña Shell ni para editar archivos: la puerta móvil no los ofrece.
PERMISOS_DEFECTO = {"ver": True, "escribir": True, "controlar": True, "pr": True, "lanzar": True, "integrar": False}
PERMISOS = tuple(PERMISOS_DEFECTO)
# Nombre de equipo con el que el celular llega a la puerta (con puerto opcional). Sin esquema, ruta ni usuario.
HOST_OK = re.compile(r"^(?=.{1,253}$)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*(:\d{1,5})?$")


class Error(Exception):
    """Fallo con una clave de catálogo, para que cada cliente lo traduzca."""

    def __init__(self, clave):
        super().__init__(clave)
        self.clave = clave


def _sha(texto):
    return hashlib.sha256(texto.encode("utf-8")).hexdigest()


class _Cerrojo:
    """Un solo proceso a la vez lee y reescribe el archivo (el panel y el comando lo comparten)."""

    def __init__(self, home):
        self.ruta = os.path.join(home, "dispositivos.lock")

    def __enter__(self):
        os.makedirs(os.path.dirname(self.ruta), exist_ok=True)
        self.fd = os.open(self.ruta, os.O_WRONLY | os.O_CREAT, 0o600)
        fcntl.flock(self.fd, fcntl.LOCK_EX)

    def __exit__(self, *_):
        fcntl.flock(self.fd, fcntl.LOCK_UN)
        os.close(self.fd)


def _leer(home):
    """Contenido válido del archivo; si falta o está roto, vacío (nadie entra)."""
    try:
        with open(os.path.join(home, ARCHIVO), encoding="utf-8") as fh:
            datos = json.load(fh)
    except (OSError, ValueError):
        datos = {}
    if not isinstance(datos, dict):
        datos = {}
    dispositivos = [d for d in datos.get("dispositivos") or [] if isinstance(d, dict)
                    and isinstance(d.get("id"), str) and isinstance(d.get("hash"), str) and len(d["hash"]) == 64]
    pendiente = datos.get("pendiente")
    if not (isinstance(pendiente, dict) and isinstance(pendiente.get("hash"), str)
            and isinstance(pendiente.get("caduca"), (int, float)) and isinstance(pendiente.get("intentos"), int)):
        pendiente = None
    return {"dispositivos": dispositivos, "pendiente": pendiente}


def _escribir(home, datos):
    os.makedirs(home, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=home, suffix=".tmp")      # mkstemp crea con 0600
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(datos, fh, ensure_ascii=False, indent=1)
        os.replace(tmp, os.path.join(home, ARCHIVO))
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _vista(d):
    """El dispositivo como lo ven los clientes: nunca lleva el hash."""
    permisos = d.get("permisos") if isinstance(d.get("permisos"), dict) else {}
    return {"id": d["id"], "nombre": str(d.get("nombre") or ""), "alta": d.get("alta") or 0, "ultimo_uso": d.get("ultimo_uso") or 0,
            "permisos": {p: permisos.get(p, PERMISOS_DEFECTO[p]) is True for p in PERMISOS},
            "avisos": bool(_aviso(d))}


def _aviso(d):
    """Endpoint de avisos del dispositivo (texto), o ""."""
    valor = d.get("aviso")
    return valor if isinstance(valor, str) else ""


def avisos(home):
    """[(id, endpoint)] de los celulares que pidieron avisos."""
    return [(d["id"], _aviso(d)) for d in _leer(home)["dispositivos"] if _aviso(d)]


def guardar_aviso(home, id_, endpoint):
    """Guarda (o quita, con "") a dónde avisar a un dispositivo. Quien llama ya validó el endpoint."""
    with _Cerrojo(home):
        datos = _leer(home)
        for d in datos["dispositivos"]:
            if d["id"] == id_:
                if endpoint:
                    d["aviso"] = str(endpoint)
                else:
                    d.pop("aviso", None)
                _escribir(home, datos)
                return True
    return False


def _nombre(valor, respaldo):
    texto = "".join(" " if unicodedata.category(c)[0] in "CZ" else c for c in str(valor or ""))
    return " ".join(texto.split())[:40].strip() or respaldo


def nuevo_codigo(home, ahora=None):
    """Crea el código de un solo uso para ligar un celular. Anula el anterior."""
    ahora = time.time() if ahora is None else ahora
    codigo = secrets.token_urlsafe(16)       # 128 bits
    with _Cerrojo(home):
        datos = _leer(home)
        datos["pendiente"] = {"hash": _sha(codigo), "caduca": ahora + VIGENCIA_CODIGO, "intentos": 0}
        _escribir(home, datos)
    return codigo


def canjear(home, codigo, nombre="", ahora=None):
    """Cambia el código por la credencial del dispositivo. Devuelve (credencial, dispositivo)."""
    ahora = time.time() if ahora is None else ahora
    codigo = codigo if isinstance(codigo, str) else ""
    with _Cerrojo(home):
        datos = _leer(home)
        pendiente = datos["pendiente"]
        if not pendiente or ahora > pendiente["caduca"]:
            if pendiente:
                datos["pendiente"] = None
                _escribir(home, datos)
            raise Error("codigo_caducado")
        if not hmac.compare_digest(_sha(codigo), pendiente["hash"]):
            pendiente["intentos"] += 1
            if pendiente["intentos"] >= INTENTOS:
                datos["pendiente"] = None
            _escribir(home, datos)
            raise Error("codigo_invalido")
        datos["pendiente"] = None            # un solo uso, también si no cabe otro dispositivo
        if len(datos["dispositivos"]) >= MAX_DISPOSITIVOS:
            _escribir(home, datos)
            raise Error("demasiados_dispositivos")
        credencial = secrets.token_urlsafe(32)   # 256 bits
        ids = {d["id"] for d in datos["dispositivos"]}
        nuevo_id = secrets.token_hex(6)
        while nuevo_id in ids:
            nuevo_id = secrets.token_hex(6)
        import mensajes
        dispositivo = {"id": nuevo_id, "nombre": _nombre(nombre, mensajes.t("celular_nombre_generico")), "alta": int(ahora),
                       "ultimo_uso": int(ahora), "permisos": dict(PERMISOS_DEFECTO), "hash": _sha(credencial)}
        datos["dispositivos"].append(dispositivo)
        _escribir(home, datos)
    return credencial, _vista(dispositivo)


def autenticar(home, credencial, ahora=None):
    """El dispositivo de esa credencial, o None. Anota el último uso (como mucho una vez por minuto)."""
    if not isinstance(credencial, str) or not credencial:
        return None
    ahora = time.time() if ahora is None else ahora
    buscado = _sha(credencial)
    encontrado = None
    for d in _leer(home)["dispositivos"]:
        if hmac.compare_digest(d["hash"], buscado):
            encontrado = d
    if not encontrado:
        return None
    if abs(ahora - (encontrado.get("ultimo_uso") or 0)) >= 60:
        with _Cerrojo(home):
            datos = _leer(home)
            for d in datos["dispositivos"]:
                if d["id"] == encontrado["id"] and hmac.compare_digest(d["hash"], buscado):
                    d["ultimo_uso"] = int(ahora)
                    _escribir(home, datos)
                    return _vista(d)
        return None                          # lo quitaron entre la lectura y la escritura
    return _vista(encontrado)


def listar(home):
    return [_vista(d) for d in _leer(home)["dispositivos"]]


def revocar(home, id_):
    """Quita el dispositivo: su credencial deja de servir al instante."""
    with _Cerrojo(home):
        datos = _leer(home)
        quedan = [d for d in datos["dispositivos"] if d["id"] != id_]
        if len(quedan) == len(datos["dispositivos"]):
            return False
        datos["dispositivos"] = quedan
        _escribir(home, datos)
    return True


def permisos(home, id_, cambios):
    """Cambia permisos conocidos (booleanos) de un dispositivo. Devuelve el dispositivo o None."""
    with _Cerrojo(home):
        datos = _leer(home)
        for d in datos["dispositivos"]:
            if d["id"] == id_:
                actuales = dict(_vista(d)["permisos"])
                for p, valor in (cambios or {}).items():
                    if p in PERMISOS and isinstance(valor, bool):
                        actuales[p] = valor
                d["permisos"] = actuales
                _escribir(home, datos)
                return _vista(d)
    return None


def permite(dispositivo, permiso):
    return bool(dispositivo) and permiso in PERMISOS and (dispositivo.get("permisos") or {}).get(permiso) is True


def activa(home, ahora=None):
    """True si la puerta móvil debe estar encendida: hay celulares ligados o un código vigente."""
    ahora = time.time() if ahora is None else ahora
    datos = _leer(home)
    pendiente = datos["pendiente"]
    return bool(datos["dispositivos"]) or bool(pendiente and ahora <= pendiente["caduca"])


def registrar(home, dispositivo, accion, agente=""):
    """Anota qué dispositivo hizo qué. Nunca el texto de la consola ni credenciales."""
    limpio = lambda v: "".join(c for c in str(v or "-") if c.isprintable() and c != "\t")[:80] or "-"
    d = dispositivo or {}
    linea = "\t".join((time.strftime("%Y-%m-%dT%H:%M:%S%z"), limpio(d.get("id")), limpio(d.get("nombre")), limpio(accion), limpio(agente))) + "\n"
    ruta = os.path.join(home, REGISTRO)
    try:
        if os.path.getsize(ruta) > MAX_REGISTRO:
            os.replace(ruta, ruta + ".1")
    except OSError:
        pass
    try:
        fd = os.open(ruta, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as fh:
            fh.write(linea)
    except OSError:
        pass


def _config(home):
    try:
        with open(os.path.join(home, "config.json"), encoding="utf-8") as fh:
            datos = json.load(fh)
    except (OSError, ValueError):
        return {}
    return datos if isinstance(datos, dict) else {}


def direccion(home):
    """Nombre público de la puerta móvil (el primero de `celular_hosts`), o "" si no hay."""
    hosts = _config(home).get("celular_hosts")
    if isinstance(hosts, list):
        for h in hosts:
            if isinstance(h, str) and HOST_OK.match(h.strip().lower()):
                return h.strip().lower()
    return ""


def guardar_direccion(home, valor):
    """Guarda el nombre público en `celular_hosts` de la configuración, sin tocar lo demás. "" lo borra."""
    if not isinstance(valor, str):
        raise Error("direccion_invalida")
    host = valor.strip().lower()
    if host:
        host = re.sub(r"^https?://", "", host)
        host = host[:-1] if host.endswith("/") else host
        if not HOST_OK.match(host):
            raise Error("direccion_invalida")
    with _Cerrojo(home):
        datos = _config(home)
        if host:
            datos["celular_hosts"] = [host]
        else:
            datos.pop("celular_hosts", None)
        ruta = os.path.join(home, "config.json")
        fd, tmp = tempfile.mkstemp(dir=home, prefix=".config-", suffix=".tmp")
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(datos, fh, ensure_ascii=False, indent=1)
        os.replace(tmp, ruta)
    return host


def enlace(home, codigo, puerto):
    """Lo que abre el celular para ligarse. El código va en el fragmento: no viaja al servidor ni queda en registros."""
    host = direccion(home)
    return f"https://{host}/m/#c={codigo}" if host else f"http://localhost:{puerto}/m/#c={codigo}"


def equipo_tailscale():
    """(instalado, nombre del equipo en la red privada). Solo consulta: no publica ni cambia nada."""
    programa = shutil.which("tailscale")
    if not programa:
        return False, ""
    try:
        r = subprocess.run([programa, "status", "--json"], capture_output=True, text=True, timeout=5)
        nombre = (json.loads(r.stdout).get("Self") or {}).get("DNSName") or ""
    except (OSError, ValueError, AttributeError, subprocess.SubprocessError):
        return True, ""
    nombre = str(nombre).rstrip(".").lower()
    return True, nombre if HOST_OK.match(nombre) else ""


def main(args):
    import config
    import puerta
    from mensajes import t
    home = config.HOME_AG
    orden = args[0] if args else ""
    if orden in ("ligar", "pair"):
        codigo = nuevo_codigo(home)
        print(t("celular_codigo", min=VIGENCIA_CODIGO // 60))
        print(f"  {codigo}")
        print(t("celular_puerta", url=f"http://localhost:{puerta.puerto_configurado()}/m/api/v1/emparejar"))
        print(t("celular_enlace", url=enlace(home, codigo, puerta.puerto_configurado())))
        if not direccion(home):
            print(t("celular_sin_direccion"))
        return 0
    if orden in ("lista", "list"):
        dispositivos = listar(home)
        if not dispositivos:
            print(t("celular_sin_dispositivos"))
        dia = lambda s: time.strftime("%Y-%m-%d", time.localtime(s)) if s else "-"
        for d in dispositivos:
            print(t("celular_fila", id=d["id"], nombre=d["nombre"], alta=dia(d["alta"]), uso=dia(d["ultimo_uso"])))
        return 0
    if orden in ("quitar", "remove") and len(args) == 2:
        if revocar(home, args[1]):
            print(t("celular_quitado", id=args[1]))
            return 0
        print(t("celular_no_existe", id=args[1]), file=sys.stderr)
        return 1
    if orden in ("direccion", "address") and len(args) <= 2:
        if len(args) == 1:
            actual = direccion(home)
            print(t("celular_direccion_actual", host=actual) if actual else t("celular_sin_direccion"))
            return 0
        try:
            host = guardar_direccion(home, "" if args[1] in ("ninguna", "none") else args[1])
        except Error:
            print(t("celular_direccion_invalida"), file=sys.stderr)
            return 1
        print(t("celular_direccion_guardada", host=host) if host else t("celular_direccion_borrada"))
        return 0
    if orden in ("red", "network") and len(args) == 1:
        instalado, nombre = equipo_tailscale()
        if not instalado:
            print(t("celular_red_falta"))
        elif nombre:
            print(t("celular_red_nombre", host=nombre))
        else:
            print(t("celular_red_sin_nombre"))
        print(t("celular_red", puerto=puerta.puerto_configurado(), host=nombre or t("celular_red_ejemplo")))
        return 0
    if orden in ("avisos", "notifications") and len(args) == 1:
        import avisos as modulo_avisos           # aquí y no arriba: avisos.py importa este módulo
        cuantos = len(avisos(home))
        print(t("celular_avisos_listos" if modulo_avisos.disponible() else "celular_avisos_sin_openssl", n=cuantos))
        return 0
    print(t("celular_uso"), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
