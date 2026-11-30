"""Comandos que un agente propone al usuario en su ultimo turno.

Funciones puras: reciben el texto de la consola (sin colores) y devuelven los comandos
detectados. Nada se ejecuta aqui; el panel los muestra y el usuario decide.
Compatible con Python 3.9.
"""
import re
import unicodedata

MAX_COMANDOS = 30
MAX_LARGO = 4000
# wrap-ansi llena la linea exactamente hasta el ancho antes de partir un token; cualquier margen
# solo convierte cortes suaves (entre palabras) en falsos cortes duros y pega tokens que van separados.
MARGEN_CORTE = 0

MOTIVOS = ("rm", "sudo", "curl_sh", "deploy", "terraform", "pulumi", "cdk", "kubectl", "helm", "git_push_force",
           "git_reset_hard", "git_clean", "sql_destructivo", "npm_publish", "gh_merge", "gh_release", "dd",
           "mkfs", "chmod_777", "ssh", "variable_sensible", "reinicia_panel")

_INICIO = r"(?:^|[\s;&|(])"
_RIESGOS = (
    ("rm", _INICIO + r"rm\s+-[a-zA-Z]*[rRf]|\brm\s+--(?:recursive|force)\b"),
    ("sudo", _INICIO + r"sudo\b"),
    ("curl_sh", r"\b(?:curl|wget)\b[^|;&]*\|\s*(?:sudo\s+)?(?:ba|z)?sh\b"),
    ("deploy", r"\bdeploy\b|--prod(?:uction)?\b"),
    ("terraform", r"\bterraform\s+(?:apply|destroy)\b"),
    ("pulumi", r"\bpulumi\s+(?:up|destroy)\b"),
    ("cdk", r"\bcdk\s+(?:deploy|destroy)\b"),
    ("kubectl", r"\bkubectl\s+(?:delete|apply)\b"),
    ("helm", r"\bhelm\s+(?:install|upgrade|uninstall|delete|rollback)\b"),
    ("git_reset_hard", r"\bgit\s+reset\b[^;&|]*--hard\b"),
    ("git_clean", r"\bgit\s+clean\b[^;&|]*\s(?:-[a-zA-Z]*f[a-zA-Z]*|--force)\b"),
    ("sql_destructivo", r"(?i)\bdrop\s+(?:table|database|schema|index|view|column)\b|\btruncate\s+(?:table\s+)?\w|\bdelete\s+from\b"),
    ("npm_publish", r"\b(?:npm|pnpm|yarn)\s+publish\b|\bcargo\s+publish\b"),
    ("gh_merge", r"\bgh\s+pr\s+merge\b"),
    ("gh_release", r"\bgh\s+release\b"),
    ("dd", _INICIO + r"dd\s+(?:\S+\s+)*(?:if|of)="),
    ("mkfs", r"\bmkfs(?:\.\w+)?\b"),
    ("chmod_777", r"\bchmod\b[^;&|]*\b777\b"),
    ("ssh", _INICIO + r"(?:ssh|scp|sftp)\s"),
    # Reinicia o quita el propio panel: la conexión del navegador se corta unos segundos.
    ("reinicia_panel", r"\bdixi-tower(?:\.cmd|\.ps1)?\s+(?:servicio|service)\s+(?:reiniciar|restart|instalar|install|quitar|uninstall)\b"
                       r"|\blaunchctl\s+(?:kickstart|bootout|kill|stop|unload)\b[^;&|]*dixi"
                       r"|\bsystemctl\b[^;&|]*\b(?:restart|stop|disable)\b[^;&|]*dixi-tower"),
)
_RIESGOS = tuple((m, re.compile(p)) for m, p in _RIESGOS)


_FLAG_FORZADO = re.compile(r"--force(?:-with-lease)?(?:=\S*)?$|-f$|\+\S+$")


_OPCIONES_CON_VALOR = frozenset(("-C", "-c", "--git-dir", "--work-tree", "--namespace"))


def _push_forzado(cmd):
    """`git ... push` con flag de empuje forzado, por tokens (sin regex con retroceso)."""
    for tramo in re.split(r"[;&|]", cmd):
        tokens = tramo.replace("(", " ").replace(")", " ").split()
        for i, t in enumerate(tokens):
            if t == "git" or t.endswith("/git"):
                j = i + 1
                while j < len(tokens) and tokens[j].startswith("-"):
                    j += 2 if tokens[j] in _OPCIONES_CON_VALOR else 1
                if j < len(tokens) and tokens[j] == "push":
                    if any(_FLAG_FORZADO.match(x) for x in tokens[j + 1:]):
                        return True
    return False


_NOMBRE_VARIABLE = re.compile(r"[A-Za-z_]\w*")
_VARIABLES_SENSIBLES = frozenset(("PATH", "PYTHONPATH", "NODE_OPTIONS", "BASH_ENV", "ENV", "PROMPT_COMMAND"))


def _variable_sensible(cmd):
    """Algun token `NOMBRE=valor` cambia una variable que altera la ejecucion o guarda un secreto."""
    for t in cmd.split():
        nombre, igual, _ = t.lstrip("(").partition("=")
        if igual and _NOMBRE_VARIABLE.fullmatch(nombre):
            if (nombre in _VARIABLES_SENSIBLES or nombre.startswith(("LD_", "DYLD_"))
                    or nombre.endswith(("_KEY", "_TOKEN", "_SECRET", "_PASSWORD"))):
                return True
    return False


def riesgos(cmd):
    if len(cmd) > MAX_LARGO:
        return list(MOTIVOS)
    res = [m for m, rx in _RIESGOS if rx.search(cmd)]
    if _push_forzado(cmd):
        res.append("git_push_force")
    if _variable_sensible(cmd):
        res.append("variable_sensible")
    return [m for m in MOTIVOS if m in res]


_VOCABULARIO = frozenset("""
git gh npm pnpm npx yarn bun deno node uv pip pip3 pipx python python3 poetry pytest ruff black eslint prettier tsc
brew apt apt-get yum dnf make cmake cargo rustc go java mvn gradle ruby gem bundle rake php composer swift xcodebuild
cd ls pwd mkdir rmdir cp mv rm touch cat echo head tail grep rg sed awk sort uniq wc cut tr tee xargs jq diff patch
chmod chown ln tar zip unzip gzip find open test time watch which env export source sleep kill ps df du date
curl wget ssh scp rsync aws gcloud az docker docker-compose kubectl helm terraform pulumi cdk sam serverless vercel
netlify heroku fly flyctl sudo dd mkfs psql mysql sqlite3 redis-cli mongosh systemctl service launchctl tmux screen
dixi-tower claude codex code vim nano bash sh zsh man less more file
""".split())
# Palabras que tambien abren frases normales: solo cuentan con rasgos de codigo.
_AMBIGUOS = frozenset("make find open test time watch go fly code date screen service patch man less more sort "
                      "head tail kill source which tee diff file".split())
_RASGO = re.compile(r"""(?:^|\s)--?[\w]|[/=|$"'`]|&&""")
_ASIGNACIONES = re.compile(r"^(?:[A-Za-z_]\w*=\S*\s+)+")
_ASIGNACION_SOLA = re.compile(r"^([A-Za-z_]\w*)=(.*)$")
_SUSTITUCION = re.compile(r'^"?\$\((.+)\)"?$|^`(.+)`$')
_VALOR_SIMPLE = re.compile(r"""^(?:"[^"]*"|'[^']*'|[^\s"'`;&|<>()]+)$""")
_ACENTOS = re.compile(r"[áéíóúñüÁÉÍÓÚÑÜ¿¡«»]")
_COMILLAS = re.compile(r"\"[^\"]*\"|'[^']*'")
_LISTA = re.compile(r"^(?:[-*•]\s|\d+[.)]\s)")
_MARCADOR = re.compile(r"<[A-Za-z][\w-]*>")
_HEREDOC = re.compile(r"(?<!<)<<(?!<)-?\s*['\"]?(\w+)['\"]?")
_ABRE = {"for": "done", "while": "done", "until": "done", "select": "done", "if": "fi", "case": "esac"}
_ABRE_RX = re.compile(r"^(?:for\s.+(?:;\s*|\s)do|while\s.+(?:;\s*|\s)do|until\s.+(?:;\s*|\s)do|if\s.+;\s*then|case\s.+\sin)\b")
_CIERRA_RX = re.compile(r"\b(?:done|fi|esac)\s*$")
_RAYA = re.compile(r"^─{10,}")
_HERRAMIENTA = re.compile(r"^(?:[\w:.\-]+(?: [\w:.\-]+)* \(MCP\)|Web (?:Search|Fetch)|[\w:.\-]+)\(")
_MODOS_CERCA = {"bash": "todo", "sh": "todo", "zsh": "todo", "shell": "todo", "console": "consola", "": "filtro"}


def _normalizar(texto):
    texto = texto.replace("\r", "").replace("\xa0", " ").replace(" ", " ").replace("​", "")
    return [l.rstrip() for l in texto.split("\n")]


def _es_prosa(s):
    if _LISTA.match(s) or s.startswith("#"):
        return True
    fuera = _COMILLAS.sub("", s)
    if _ACENTOS.search(fuera):
        return True
    return len(s.split()) >= 8 and re.search(r",(?:\s|$)", fuera) is not None


def _es_asignacion(s):
    """Una asignacion con sustitucion solo se mira un nivel: lo de dentro no puede ser otra (sin recursion)."""
    m = _ASIGNACION_SOLA.match(s)
    if not m:
        return False
    nombre, valor = m.groups()
    sub = _SUSTITUCION.match(valor)
    if sub:
        return _es_comando((sub.group(1) or sub.group(2)).strip(), anidado=True)
    return re.fullmatch(r"[A-Z_][A-Z0-9_]*", nombre) is not None and _VALOR_SIMPLE.match(valor) is not None


def _es_comando(s, anidado=False):
    if _es_prosa(s):
        return False
    if not anidado and _es_asignacion(s):
        return True
    resto = _ASIGNACIONES.sub("", s)
    palabras = resto.split()
    if not palabras:
        return False
    p = palabras[0]
    if p in _ABRE and _ABRE_RX.match(resto):
        return True
    if p.startswith(("./", "~/", "/", "../")):
        return True
    if p not in _VOCABULARIO:
        return False
    if p in _AMBIGUOS:
        return _RASGO.search(resto[len(p):]) is not None
    return True


def _comillas_abiertas(texto):
    estado, i, n = None, 0, len(texto)
    while i < n:
        c = texto[i]
        if estado == "'":
            if c == "'":
                estado = None
        elif c == "\\":
            i += 1
        elif estado == '"':
            if c == '"':
                estado = None
        elif c in "'\"":
            estado = c
        i += 1
    return estado is not None


def _texto_comando(cmd, extra, multilinea):
    cmd = cmd.rstrip()
    if cmd.endswith("\\"):
        cmd = cmd[:-1].rstrip()
    texto = "\n".join([cmd] + extra).strip()
    aviso = "copialo" if multilinea else None
    if aviso is None and _comillas_abiertas(texto):
        aviso = "copialo"
    if aviso is None and _MARCADOR.search(texto):
        aviso = "completalo"
    return {"texto": texto, "riesgo": riesgos(texto), "ejecutable": aviso is None, "aviso": aviso}


def _comandos(lineas, fuera):
    """Extrae comandos de un tramo. `fuera`: aplicar el filtro a lo que no esta en una cerca."""
    base = "filtro" if fuera else None
    modo, cerca, salida, res, i, n = base, False, False, [], 0, len(lineas)
    while i < n:
        s = lineas[i].strip()
        i += 1
        if s.startswith("```"):
            cerca = not cerca
            modo = _MODOS_CERCA.get(s[3:].strip().lower()) if cerca else base
            salida = False
            continue
        if not s:
            salida = False
            continue
        if modo is None or s.startswith("#") or len(s) > MAX_LARGO:
            continue
        m = re.match(r"[$%] (.+)", s)
        if m:
            cmd, salida = m.group(1).strip(), True
        elif modo == "consola" or salida:
            continue
        elif modo == "todo":
            cmd = s
        elif s.startswith("! ") and _es_comando(s[2:].strip()):
            cmd = s[2:].strip()
        elif _es_comando(s):
            cmd = s
        else:
            continue
        while i < n and (cmd.endswith("\\") or re.search(r"(?:&&|\|\||\|)$", cmd)):
            sig = lineas[i].strip()
            if not sig:
                break
            cmd = (cmd[:-1].rstrip() if cmd.endswith("\\") else cmd) + " " + sig
            i += 1
            if len(cmd) > MAX_LARGO:
                break
        if len(cmd) > MAX_LARGO:
            continue
        extra = []
        h = _HEREDOC.search(cmd)
        palabra = cmd.split()[0] if cmd.split() else ""
        if h:
            cierre = lambda l, t=h.group(1): l.strip() == t
        elif palabra in _ABRE and _ABRE_RX.match(cmd) and not _CIERRA_RX.search(cmd):
            cierre = lambda l, t=_ABRE[palabra]: l.strip().startswith(t)
        else:
            cierre = None
        if cierre:
            while i < n:
                extra.append(lineas[i].rstrip())
                i += 1
                if cierre(extra[-1]):
                    break
        res.append(_texto_comando(cmd, extra, cierre is not None))
    return res


def _unir_cortes(lineas, ancho):
    """Une las lineas que el motor corto a mano al llegar al ancho de la terminal."""
    out, prev = [], ""
    for l in lineas:
        sangria = len(l) - len(l.lstrip())
        if out and prev.strip() and l.strip() and sangria == len(prev) - len(prev.lstrip()) \
                and len(prev) + 2 + 1 + len(l.split()[0]) > ancho:
            # Corte duro: la terminal solo parte un token si no cabe en toda la linea, y llena la
            # linea hasta el borde; un token que cabria entero no se parte, asi que ahi si hay espacio.
            duro = (len(prev) + 2 >= ancho - MARGEN_CORTE
                    and len(prev.split()[-1]) + len(l.split()[0]) > ancho - 2 - MARGEN_CORTE)
            out[-1] += ("" if duro else " ") + l.strip()
        else:
            out.append(l)
        prev = l
    return out


def _bloques_claude(lineas):
    """Bloques de texto del asistente (`⏺ ...`) del ultimo turno, sin herramientas ni texto del usuario."""
    fin = len(lineas)
    for i in range(len(lineas) - 2, -1, -1):
        if _RAYA.match(lineas[i]) and lineas[i + 1].startswith("❯"):
            fin = i
            break
    inicio = 0
    for i in range(fin - 1, -1, -1):
        if lineas[i].startswith("❯"):
            inicio = i
            break
    bloques, actual = [], None
    tramo = lineas[inicio:fin]
    for k, l in enumerate(tramo):
        if l.startswith("  ") and l.lstrip().startswith("⎿"):
            actual = None
        elif l and not l.startswith(" "):
            sig = next((x for x in tramo[k + 1:k + 3] if x.strip()), "")
            herramienta = _HERRAMIENTA.match(l[2:]) or sig.lstrip().startswith("⎿")
            texto = l.startswith("⏺ ") and not herramienta
            actual = [] if texto else None
            if texto:
                bloques.append(actual)
        elif actual is not None:
            actual.append(l[2:] if l.startswith("  ") else l.strip())
    return bloques


def extraer(texto, ancho, motor="claude"):
    lineas = _normalizar(texto)
    if motor == "claude":
        encontrados = []
        for b in _bloques_claude(lineas):
            encontrados += _comandos(_unir_cortes(b, ancho), True)
    else:
        inicio = max(0, len(lineas) - 400)
        for i in range(len(lineas) - 1, -1, -1):
            if lineas[i].startswith(("›", "❯")):
                inicio = i + 1
                break
        encontrados = _comandos(lineas[inicio:], False)
    vistos, unicos = set(), []
    for c in encontrados:
        if len(c["texto"]) > MAX_LARGO or any(unicodedata.category(ch) == "Cf" for ch in c["texto"]):
            continue
        if c["texto"] not in vistos:
            vistos.add(c["texto"])
            unicos.append(c)
    return {"comandos": unicos[:MAX_COMANDOS], "truncado": len(unicos) > MAX_COMANDOS}
