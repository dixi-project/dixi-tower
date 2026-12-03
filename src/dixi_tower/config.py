"""Configuración de la torre de agentes.

Dos niveles:
- **Global** (`~/.agentes/config.json`): valores con los que nace cada agente.
- **Por agente** (clave `config` de `~/.agentes/estado/<agente>.json`): copia que
  se toma al lanzarlo y que se puede cambiar después sin afectar a los demás.

Uso como programa:
  config.py global                          imprime la configuración global
  config.py valor <clave>                   imprime un valor global (p. ej. tope_revision)
  config.py proyectos                       imprime la carpeta de proyectos en uso (vacía si no hay)
  config.py agente <agente>                 imprime la de un agente
  config.py historial_tmux                  imprime las líneas que debe guardar tmux (el mayor)
  config.py nueva [--motor M] [--autonomia A]   global + lo indicado, validada
"""
import glob
import json
import os
import re
import sys
from urllib.parse import urlsplit


def _carpeta_de_datos():
    """`~/.dixi-tower`, salvo que se indique otra. Las instalaciones anteriores al
    nombre Dixi Tower usaban `~/.agentes`: si solo existe esa, se sigue usando."""
    for variable in ("DIXI_TOWER_HOME", "DIXI_AGENTES_HOME"):
        if os.environ.get(variable):
            return os.environ[variable]
    nueva, anterior = os.path.expanduser("~/.dixi-tower"), os.path.expanduser("~/.agentes")
    return anterior if os.path.isdir(anterior) and not os.path.isdir(nueva) else nueva


def entorno(nuevo, anterior, respaldo=""):
    """Variable de entorno con su nombre actual o, si no está, con el anterior."""
    return os.environ.get(nuevo) or os.environ.get(anterior) or respaldo


HOME_AG = _carpeta_de_datos()
MOTORES = ("claude", "codex")          # motores con soporte propio
NOMBRE_MOTOR = re.compile(r"^[a-z0-9][a-z0-9_-]{0,29}$")
AUTONOMIAS = ("supervisada", "equilibrada", "autonoma")
# Qué se le cuenta al agente tras ejecutar sus comandos propuestos en tu terminal:
# detalle (comandos y su salida), aviso (solo qué se ejecutó) o nada.
RELEVOS = ("detalle", "aviso", "nada")
PREDETERMINADA = {
    "motor": "claude",
    "autonomia": "equilibrada",
    "relevo": "detalle",
    # Subagentes que el agente puede tener abiertos a la vez.
    "subagentes": {"permitidos": True, "max": 3},
    # Porcentajes de uso de la cuenta a partir de los cuales el agente deja de
    # trabajar. 0 = sin límite. «sesion» es la ventana de 5 horas.
    "limites": {"semana": 80, "sesion": 0},
    # Solo global. Con la integración de tareas (tasks/TASKS.md): no lanzar en un
    # proyecto que tenga más de este número de tareas en revisión. 0 = sin tope.
    "tope_revision": 0,
    # Continuar solo a un agente que termina su turno con [[dixi:sigo]] (auto.py).
    # Apagado por defecto; `max` envíos seguidos y `espera` segundos de gracia.
    "auto_continuar": {"activo": False, "max": 3, "espera": 45},
    # Líneas que se pueden subir en la consola y en la terminal del agente (history-limit
    # de tmux). Solo vale para ventanas nuevas: un agente abierto lo toma al encenderse.
    "historial": 2000,
}


def _entero(valor, minimo, maximo, respaldo):
    try:
        return max(minimo, min(maximo, int(valor)))
    except (TypeError, ValueError):
        return respaldo


def normalizar(datos, base=None):
    """Devuelve una configuración completa y válida: `datos` sobre `base`."""
    base = base or PREDETERMINADA
    datos = datos if isinstance(datos, dict) else {}
    sub = datos.get("subagentes") if isinstance(datos.get("subagentes"), dict) else {}
    lim = datos.get("limites") if isinstance(datos.get("limites"), dict) else {}
    aut = datos.get("auto_continuar") if isinstance(datos.get("auto_continuar"), dict) else {}
    base_aut = base.get("auto_continuar") or PREDETERMINADA["auto_continuar"]
    return {
        "motor": datos.get("motor") if datos.get("motor") in motores_disponibles() else base["motor"],
        "autonomia": datos.get("autonomia") if datos.get("autonomia") in AUTONOMIAS else base["autonomia"],
        "relevo": datos.get("relevo") if datos.get("relevo") in RELEVOS else base.get("relevo", "detalle"),
        "subagentes": {
            "permitidos": bool(sub["permitidos"]) if "permitidos" in sub else base["subagentes"]["permitidos"],
            "max": _entero(sub.get("max"), 1, 20, base["subagentes"]["max"]),
        },
        "limites": {
            "semana": _entero(lim.get("semana"), 0, 100, base["limites"]["semana"]),
            "sesion": _entero(lim.get("sesion"), 0, 100, base["limites"]["sesion"]),
        },
        "tope_revision": _entero(datos.get("tope_revision"), 0, 99, base.get("tope_revision", 0)),
        "historial": _entero(datos.get("historial"), 100, 50000, base.get("historial", PREDETERMINADA["historial"])),
        "auto_continuar": {
            "activo": aut["activo"] if isinstance(aut.get("activo"), bool) else base_aut["activo"],
            "max": _entero(aut.get("max"), 1, 10, base_aut["max"]),
            "espera": _entero(aut.get("espera"), 10, 600, base_aut["espera"]),
        },
    }


def motores_propios():
    """Motores que el usuario definió en la configuración global, clave `motores`:

        "motores": {"aider": {"comando": "aider --message {instruccion}",
                              "reanudar": "aider --restore-chat-history"}}

    `comando` abre la sesión; `{instruccion}` se sustituye por el encargo y
    `{reglas}` por las reglas del agente. `reanudar` es opcional.
    """
    crudo = _leer(ruta_global()).get("motores")
    limpios = {}
    if isinstance(crudo, dict):
        for nombre, d in crudo.items():
            if (isinstance(nombre, str) and NOMBRE_MOTOR.match(nombre) and nombre not in MOTORES
                    and isinstance(d, dict) and isinstance(d.get("comando"), str) and d["comando"].strip()):
                limpios[nombre] = {"comando": d["comando"].strip()}
                if isinstance(d.get("reanudar"), str) and d["reanudar"].strip():
                    limpios[nombre]["reanudar"] = d["reanudar"].strip()
    return limpios


# Servidores de modelos locales: nombre visible, url por defecto y token que espera
# su API compatible con Anthropic (no es una llave: el servidor no la comprueba).
PROVEEDORES = {
    "ollama": {"nombre": "Ollama", "url": "http://localhost:11434", "token": "ollama"},
    "lmstudio": {"nombre": "LM Studio", "url": "http://localhost:1234", "token": "lmstudio"},
}
MODELO_LOCAL = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:/+-]{0,79}$")
HOSTS_LOCALES = ("localhost", "127.0.0.1", "::1")


def validar_url_local(url):
    """`http://<host local>[:puerto]` sin barra final, o None. Solo este equipo: ni la
    nube ni otra máquina de la red, para que el código nunca salga de aquí."""
    if not isinstance(url, str) or not url.strip():
        return None
    try:
        p = urlsplit(url.strip())
        puerto = p.port
    except ValueError:
        return None
    if (p.scheme != "http" or p.hostname not in HOSTS_LOCALES or p.username or p.password
            or p.path not in ("", "/") or p.query or p.fragment):
        return None
    host = "[::1]" if p.hostname == "::1" else p.hostname
    return f"http://{host}" + (f":{puerto}" if puerto else "")


def modelos_locales():
    """Modelos servidos en este equipo, clave global `modelos_locales`:

        "modelos_locales": {"qwen": {"motor": "claude", "proveedor": "ollama",
                                     "modelo": "qwen3-coder:30b", "url": "http://localhost:11434"}}

    `motor` es claude o codex (conserva hooks, marca de cierre y auto-continuar);
    `proveedor` es ollama o lmstudio; `url` es opcional y solo local. Codex usa el
    puerto por defecto de su proveedor (`--oss`). Una entrada no válida se descarta.
    """
    crudo = _leer(ruta_global()).get("modelos_locales")
    propios = motores_propios()
    limpios = {}
    if not isinstance(crudo, dict):
        return limpios
    for nombre, d in crudo.items():
        if (not isinstance(nombre, str) or not NOMBRE_MOTOR.match(nombre) or nombre in MOTORES
                or nombre in propios or not isinstance(d, dict)):
            continue
        motor, prov, modelo = d.get("motor"), d.get("proveedor"), d.get("modelo")
        if motor not in MOTORES or prov not in PROVEEDORES or not isinstance(modelo, str) or not MODELO_LOCAL.match(modelo):
            continue
        url = PROVEEDORES[prov]["url"] if d.get("url") in (None, "") else validar_url_local(d.get("url"))
        if url is None or (motor == "codex" and url != PROVEEDORES[prov]["url"]):
            continue
        limpios[nombre] = {"motor": motor, "proveedor": prov, "modelo": modelo, "url": url}
    return limpios


def motor_base(motor):
    """claude o codex si el motor es uno de ellos o un modelo local sobre ellos; si no, None."""
    if motor in MOTORES:
        return motor
    local = modelos_locales().get(motor)
    return local["motor"] if local else None


def motores_disponibles():
    return list(MOTORES) + sorted(set(motores_propios()) | set(modelos_locales()))


def tablero():
    """Dirección de tu tablero de tareas (clave `tablero`), para enlazarlo desde el panel.

    Opcional: sin ella el panel no muestra el enlace. Solo se aceptan http y https.
    """
    url = _leer(ruta_global()).get("tablero")
    if isinstance(url, str) and url.strip().lower().startswith(("http://", "https://")):
        return url.strip()
    return None


NOMBRE_PROYECTO = re.compile(r"^\w[\w.-]{0,79}$")
COLA = {"proyectos": [], "max_agentes": 1}


def validar_cola(valor):
    """Qué guardar como `cola`: proyectos donde la torre lanza sola la siguiente tarea del
    tablero al entregar un agente (cola.py), y cuántos agentes a la vez por proyecto.
    Solo global. Sanea en vez de rechazar; un valor que no es objeto lanza ValueError."""
    if not isinstance(valor, dict):
        raise ValueError("p_config_invalida")
    proyectos = []
    for p in valor.get("proyectos") if isinstance(valor.get("proyectos"), list) else []:
        if isinstance(p, str) and NOMBRE_PROYECTO.match(p) and p not in proyectos and len(proyectos) < 100:
            proyectos.append(p)
    return {"proyectos": proyectos, "max_agentes": _entero(valor.get("max_agentes"), 1, 5, COLA["max_agentes"])}


def cola():
    """La cola de tareas guardada; apagada (sin proyectos) por defecto."""
    crudo = _leer(ruta_global()).get("cola")
    try:
        return validar_cola(crudo)
    except ValueError:
        return dict(COLA, proyectos=[])


def carpeta_proyectos():
    """Carpeta donde viven tus repositorios, o "" si se eligió no tener ninguna.

    Manda la clave `carpeta_proyectos` de la configuración; si no está, la variable
    de entorno y, al final, ~/projects.
    """
    valor = _leer(ruta_global()).get("carpeta_proyectos")
    if isinstance(valor, str):
        return valor
    return entorno("DIXI_TOWER_PROJECTS", "DIXI_PROYECTOS_DIR", os.path.expanduser("~/projects"))


def origen_carpeta():
    """De dónde sale la carpeta: "config", "DIXI_TOWER_PROJECTS", "DIXI_PROYECTOS_DIR" o "predeterminada"."""
    if isinstance(_leer(ruta_global()).get("carpeta_proyectos"), str):
        return "config"
    for variable in ("DIXI_TOWER_PROJECTS", "DIXI_PROYECTOS_DIR"):
        if os.environ.get(variable):
            return variable
    return "predeterminada"


def _con_control(texto):
    return any(ord(c) < 32 or ord(c) == 127 for c in texto)


def validar_carpeta(valor):
    """Qué guardar como `carpeta_proyectos`: None (borrar la clave), "" (ninguna) o una ruta absoluta."""
    if valor is None:
        return None
    if not isinstance(valor, str) or len(valor) > 1024 or _con_control(valor):
        raise ValueError("p_carpeta_invalida")
    if not valor.strip(" "):
        return ""
    ruta = os.path.expanduser(valor.strip(" "))
    if not os.path.isabs(ruta) or not os.path.isdir(ruta):
        raise ValueError("p_carpeta_invalida")
    return os.path.abspath(ruta)


def validar_tablero(valor):
    """Qué guardar como `tablero`: None (borrar la clave) o una dirección http(s) con host."""
    if valor is None or valor == "":
        return None
    if not isinstance(valor, str):
        raise ValueError("p_tablero_invalido")
    url = valor.strip(" ")
    try:
        ok = (0 < len(url) <= 2048 and not any(c.isspace() or ord(c) < 32 or ord(c) == 127 for c in url)
              and url.lower().startswith(("http://", "https://")) and bool(urlsplit(url).netloc))
    except ValueError:
        ok = False
    if not ok:
        raise ValueError("p_tablero_invalido")
    return url


def _leer(ruta):
    try:
        with open(ruta, encoding="utf-8") as fh:
            return json.load(fh)
    except Exception:
        return {}


def _escribir(ruta, datos):
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    tmp = ruta + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(datos, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, ruta)


def ruta_global():
    return os.path.join(HOME_AG, "config.json")


def ruta_estado(agente):
    return os.path.join(HOME_AG, "estado", f"{agente}.json")


def global_():
    return normalizar(_leer(ruta_global()))


def guardar_global(datos):
    """Guarda la global. Conserva toda clave del archivo que no gestiona `normalizar`
    (motores propios, modelos locales, tablero, carpeta_proyectos, desconocidas). Si algo no es válido,
    lanza ValueError sin tocar el archivo."""
    datos = datos if isinstance(datos, dict) else {}
    actual = _leer(ruta_global())
    nueva = dict(actual) if isinstance(actual, dict) else {}
    nueva.update(normalizar(datos, global_()))
    for clave, validar in (("carpeta_proyectos", validar_carpeta), ("tablero", validar_tablero), ("cola", validar_cola)):
        if clave in datos:
            valor = validar(datos[clave])
            if valor is None:
                nueva.pop(clave, None)
            else:
                nueva[clave] = valor
    _escribir(ruta_global(), nueva)
    return nueva


def historial_tmux():
    """Líneas que guarda tmux: el mayor de la global y de cada agente. En tmux 3.8 el
    history-limit es de la sesión y se aplica en vivo a todas sus ventanas, así que no
    puede variar por agente; el panel muestra a cada uno solo las suyas."""
    valores = [global_()["historial"]]
    for ruta in glob.glob(os.path.join(HOME_AG, "estado", "*.json")):
        valores.append(de_agente(os.path.basename(ruta)[:-5])["historial"])
    return max(valores)


def de_agente(agente):
    """La del agente; si nació antes de existir la configuración, la global."""
    return normalizar(_leer(ruta_estado(agente)).get("config"), global_())


def guardar_agente(agente, datos):
    estado = _leer(ruta_estado(agente))
    if not estado:
        raise KeyError(agente)
    estado["config"] = normalizar(datos, de_agente(agente))
    _escribir(ruta_estado(agente), estado)
    return estado["config"]


def ruta_reglas_propias():
    """Reglas que el usuario añade a las de todo agente (archivo opcional)."""
    return os.path.join(HOME_AG, "reglas.md")


MAX_REGLAS = 20000


def leer_reglas_propias():
    """Texto de las reglas propias de la instalación, o "" si no hay."""
    try:
        with open(ruta_reglas_propias(), encoding="utf-8") as fh:
            return fh.read()
    except OSError:
        return ""


def guardar_reglas_propias(texto):
    """Guarda las reglas propias (Configuración › Reglas). Vacías → se borra el archivo.
    Aplican a los agentes que arranquen o se reanuden después."""
    if not isinstance(texto, str):
        raise ValueError("p_config_invalida")
    if len(texto) > MAX_REGLAS:
        raise ValueError("p_reglas_largas")
    ruta = ruta_reglas_propias()
    if not texto.strip():
        try:
            os.remove(ruta)
        except FileNotFoundError:
            pass
        return
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    tmp = ruta + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(texto.rstrip() + "\n")
    os.replace(tmp, ruta)


def uso(agente):
    """Último uso de la cuenta que reportó la sesión del agente (puede no existir)."""
    return _leer(os.path.join(HOME_AG, "uso", f"{agente}.json"))


def limite_alcanzado(agente, idioma=None):
    """Texto del límite superado, o '' si el agente puede seguir."""
    from mensajes import t
    conf = de_agente(agente)
    if conf["motor"] in modelos_locales():
        return ""                  # un modelo local no gasta la suscripción
    lim, u = conf["limites"], uso(agente)
    for clave in ("semana", "sesion"):
        tope, valor = lim[clave], u.get(clave)
        if tope and isinstance(valor, (int, float)) and valor >= tope:
            return t("limite_texto", idioma, nombre=t("limite_" + clave, idioma), valor=f"{valor:.0f}", tope=tope)
    return ""


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["valor"] and len(args) == 2:
        print(global_().get(args[1], ""))
        sys.exit(0)
    if args[:1] == ["proyectos"]:
        print(carpeta_proyectos())
        sys.exit(0)
    if args[:1] == ["historial_tmux"]:
        print(historial_tmux())
        sys.exit(0)
    if args[:1] == ["agente"] and len(args) == 2:
        salida = de_agente(args[1])
    elif args[:1] == ["nueva"]:
        cambios = {}
        for clave in ("motor", "autonomia"):
            if f"--{clave}" in args:
                valor = args[args.index(f"--{clave}") + 1]
                permitidos = motores_disponibles() if clave == "motor" else AUTONOMIAS
                valor = {"supervised": "supervisada", "balanced": "equilibrada", "autonomous": "autonoma"}.get(valor, valor)
                if valor and valor not in permitidos:
                    from mensajes import t
                    sys.exit(t("valor_invalido", clave=clave, valor=valor, ops=", ".join(permitidos)))
                if valor:
                    cambios[clave] = valor
        salida = normalizar({**global_(), **cambios}, global_())
    else:
        salida = global_()
    print(json.dumps(salida, ensure_ascii=False))
