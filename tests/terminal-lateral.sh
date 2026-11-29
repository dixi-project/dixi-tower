#!/usr/bin/env bash
# Pruebas del panel lateral plegable de la terminal del agente.
#
# Todo ocurre en una carpeta temporal (HOME y datos propios). No usa tmux ni el
# panel HTTP: llama a panel.pagina(), panel.CSS, panel.JS y panel.CAT. La
# estructura del HTML se comprueba con un analizador de la biblioteca estándar.
#
#   tests/terminal-lateral.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-lateral.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export T SRC PYTHONPATH="$SRC"
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos"
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
export LANG=en_US.UTF-8
fallos=0 aciertos=0
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 6 | cut -c1-220 | sed 's/^/         | /'; fi
  return 0
}
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos" "$T/aux"

cat > "$T/aux/lateral.py" <<'PY'
import html, re, sys
from collections import Counter
from html.parser import HTMLParser
import panel

VACIOS = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}
CLAVES = ("term_pestana_aria", "term_plegar_ayuda", "term_ancho", "term_ancho_valor", "term_ancho_ayuda")
# Ids de la terminal que existen hoy (verificados en pagina()) y deben seguir una sola vez.
IDS_ACTUALES = ("shell", "sh-t", "sh-carpeta", "sh-plegar", "sh-props", "p-barra", "p-todos", "p-ejecutar",
                "p-cancelar", "p-estado", "sh-term", "sh-cerrada", "sh-abrir", "sh-form", "sh-input",
                "sh-cerrar", "sh-error", "b-term", "b-ejecutar")
IDS_NUEVOS = ("lateral", "sh-pestana", "sh-sep")


class Arbol(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.nodos, self.pila, self.cierres = [], [], []
        self.orden = 0

    def handle_starttag(self, tag, attrs):
        n = {"tag": tag, "attrs": dict(attrs), "padre": self.pila[-1] if self.pila else None,
             "ini": self.orden, "fin": None, "hijos": []}
        self.orden += 1
        if n["padre"] is not None:
            n["padre"]["hijos"].append(n)
        self.nodos.append(n)
        if tag not in VACIOS:
            self.pila.append(n)

    def handle_endtag(self, tag):
        for i in range(len(self.pila) - 1, -1, -1):
            if self.pila[i]["tag"] == tag:
                for n in self.pila[i:]:
                    n["fin"] = self.orden
                del self.pila[i:]
                self.orden += 1
                return

    def por_id(self, i):
        return [n for n in self.nodos if n["attrs"].get("id") == i]


def arbol(idioma):
    a = Arbol()
    a.feed(panel.pagina(idioma))
    a.close()
    return a


def uno(a, i, idioma):
    r = a.por_id(i)
    assert len(r) == 1, f"[{idioma}] #{i}: {len(r)} apariciones, esperado 1"
    return r[0]


def ancestros(n):
    while n["padre"] is not None:
        n = n["padre"]
        yield n


def bloque(texto, apertura):
    """Cuerpo (entre llaves) del primer bloque que empieza por `apertura`, o None."""
    i = texto.find(apertura)
    if i < 0:
        return None
    j = i + len(apertura)
    prof, k = 1, j
    while k < len(texto) and prof:
        prof += {"{": 1, "}": -1}.get(texto[k], 0)
        k += 1
    return texto[j:k - 1]


def bloques(texto, apertura):
    out, desde = [], 0
    while True:
        i = texto.find(apertura, desde)
        if i < 0:
            return out
        out.append(bloque(texto[i:], apertura))
        desde = i + len(apertura)


def caso_estructura(idioma):
    a = arbol(idioma)
    lat, sh = uno(a, "lateral", idioma), uno(a, "shell", idioma)
    app = lat["padre"]
    assert app and app["tag"] == "div" and "app" in app["attrs"].get("class", "").split(), \
        f"[{idioma}] #lateral no es hijo directo de .app"
    main = [h for h in app["hijos"] if h["tag"] == "main"]
    assert len(main) == 1, f"[{idioma}] .app debe tener un <main> hijo directo"
    assert lat["ini"] > main[0]["fin"], f"[{idioma}] #lateral no está después de </main>"
    assert app["hijos"][-1] is lat or lat["fin"] <= app["fin"], f"[{idioma}] #lateral fuera de .app"
    assert sh["tag"] == "aside", f"[{idioma}] #shell es <{sh['tag']}>, esperado <aside>"
    assert sh["attrs"].get("aria-labelledby") == "sh-t", f"[{idioma}] #shell sin aria-labelledby=sh-t"
    assert lat in list(ancestros(sh)), f"[{idioma}] #shell no está dentro de #lateral"
    det = uno(a, "detalle", idioma)
    assert det not in list(ancestros(sh)), f"[{idioma}] #shell sigue dentro de #detalle"
    assert main[0] not in list(ancestros(sh)), f"[{idioma}] #shell sigue dentro de <main>"


def caso_aria(idioma):
    a = arbol(idioma)
    for i in ("b-term", "sh-pestana", "sh-plegar"):
        n = uno(a, i, idioma)
        assert n["tag"] == "button", f"[{idioma}] #{i} no es <button>"
        assert n["attrs"].get("aria-controls") == "shell", f"[{idioma}] #{i} sin aria-controls=shell"
        assert n["attrs"].get("aria-expanded") in ("true", "false"), f"[{idioma}] #{i} sin aria-expanded"
    sep = uno(a, "sh-sep", idioma)["attrs"]
    esperado = {"role": "separator", "aria-orientation": "vertical", "tabindex": "0", "aria-controls": "shell"}
    for k, v in esperado.items():
        assert sep.get(k) == v, f"[{idioma}] #sh-sep {k}={sep.get(k)!r}, esperado {v!r}"
    for k in ("aria-valuemin", "aria-valuemax", "aria-valuenow", "aria-label"):
        assert sep.get(k), f"[{idioma}] #sh-sep sin {k}"
    for k in ("aria-valuemin", "aria-valuemax", "aria-valuenow"):
        assert re.fullmatch(r"\d+", sep[k]), f"[{idioma}] #sh-sep {k} no numérico: {sep[k]!r}"
    t = uno(a, "sh-t", idioma)
    assert t["tag"] == "h3" and t["attrs"].get("tabindex") == "-1", f"[{idioma}] #sh-t sin tabindex=-1"


def caso_ids(idioma):
    a = arbol(idioma)
    cuenta = Counter(n["attrs"]["id"] for n in a.nodos if "id" in n["attrs"])
    dup = sorted(i for i, c in cuenta.items() if c > 1)
    assert not dup, f"[{idioma}] ids duplicados: {dup}"
    faltan = [i for i in IDS_ACTUALES + IDS_NUEVOS if cuenta[i] != 1]
    assert not faltan, f"[{idioma}] ids que no aparecen exactamente una vez: {faltan}"


def caso_i18n(_):
    es, en = panel.CAT["es"], panel.CAT["en"]
    assert set(es) == set(en), f"claves distintas: {sorted(set(es) ^ set(en))}"
    for k in CLAVES:
        assert k in es and k in en, f"falta la clave {k}"
        assert es[k] != en[k], f"{k}: es y en idénticos"
    for k in ("term_pestana_aria", "term_ancho_valor"):
        assert "{n}" in es[k] and "{n}" in en[k], f"{k} sin marcador {{n}}"
    for i in ("es", "en"):
        h = panel.pagina(i)
        for k in CLAVES:
            assert html.escape(panel.CAT[i][k], quote=True) in h or html.escape(panel.CAT[i][k], quote=False) in h, \
                f"[{i}] {k} no se renderiza en la página"


def caso_css(_):
    css = re.sub(r"\s+", "", panel.CSS)
    assert "max-height:62vh" not in css, "CSS conserva max-height:62vh"
    assert "con-shell#term" not in css, "CSS conserva #detalle.con-shell #term"
    assert any(g.replace(" ", "") in css for g in ("grid-template-columns:330px minmax(0,1fr) auto",
                                                   "grid-template-columns:var(--lado-ancho,330px) minmax(0,1fr) auto")), \
        "CSS sin grid-template-columns:330px (o var(--lado-ancho,330px)) minmax(0,1fr) auto"
    rm = bloques(css, "@media(prefers-reduced-motion:reduce){")
    assert any("#shell{animation:none" in b for b in rm), "sin prefers-reduced-motion que anule la animación de #shell"
    est = bloques(css, "@media(max-width:820px){")
    assert est, "sin media query max-width:820px"
    assert any("#shell{" in b and "position:fixed" in b.split("#shell{", 1)[1].split("}", 1)[0] for b in est), \
        "en max-width:820px #shell no es position:fixed"


def caso_js(_):
    js = panel.JS
    for s in ("torre.sh.ancho", "torre.sh.abierto", "setPointerCapture", "ArrowLeft", "ArrowRight", "'Home'",
              "'End'", "aria-valuenow", "matchMedia('(max-width:820px)')", "inert", "aria-modal"):
        assert s in js, f"JS sin {s}"
    esc = [m.start() for m in re.finditer(r"shSec\.addEventListener\('keydown'", js)]
    assert esc, "JS sin shSec.addEventListener('keydown', ...)"
    assert any("Escape" in js[i:i + 700] for i in esc), "el Escape del panel no se escucha sobre shSec"
    assert not re.search(r"document\.addEventListener\('keydown'[^;]{0,300}Escape[^;]{0,300}shMostrar", js), \
        "el Escape que pliega el panel se escucha en document"


def caso_reset(_):
    js = panel.JS
    cuerpo = bloque(js, "function shReset(){")
    assert cuerpo is not None, "no existe function shReset(){"
    assert "shMostrar(false)" not in cuerpo, "shReset sigue plegando con shMostrar(false)"
    assert "colaId++" in cuerpo, "shReset ya no cancela la cola (colaId++)"


globals()["caso_" + sys.argv[1]](sys.argv[2] if len(sys.argv) > 2 else None)
PY
caso() { (cd "$SRC" && python3 -B "$T/aux/lateral.py" "$@"); }

echo "Estructura y accesibilidad"
for i in es en; do
  debe "1. [$i] #lateral hijo de .app tras </main>; #shell es <aside aria-labelledby=sh-t> fuera de #detalle" "caso estructura $i"
  debe "2. [$i] ARIA de #b-term, #sh-pestana, #sh-plegar, #sh-sep y #sh-t" "caso aria $i"
  debe "3. [$i] ids únicos y presentes (terminal actual + lateral, sh-pestana, sh-sep)" "caso ids $i"
done

echo "Catálogos"
debe "4. cinco claves nuevas iguales en es/en y renderizadas en la página" "caso i18n"

echo "CSS y JS"
debe "5. CSS: rejilla de 3 columnas, reduced-motion, estrecho fixed; sin max-height:62vh ni con-shell #term" "caso css"
debe "6a. JS: persistencia, Escape sobre shSec, arrastre, teclado, matchMedia, inert, aria-modal" "caso js"
debe "6b. shReset cancela la cola (colaId++) y no pliega (sin shMostrar(false))" "caso reset"

echo
echo "$aciertos ok, $fallos con fallos"
[ "$fallos" -eq 0 ]
