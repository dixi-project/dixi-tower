#!/usr/bin/env bash
# Pruebas de los ajustes del panel (PR A): nombre en la línea 1 de la lista, A-/A+ en la
# terminal lateral, ayuda del teclado discreta y barra de agentes redimensionable.
#
# Todo ocurre en una carpeta temporal (HOME y datos propios). No usa tmux ni el panel
# HTTP: llama a panel.pagina(), panel.lista(), panel.CSS, panel.JS y panel.CAT. La
# estructura del HTML se comprueba con un analizador de la biblioteca estándar.
#
# Contrato que fijan estas pruebas:
#   lista        en cada fila el primer <span> es .n; el title del botón es el texto completo;
#                CSS: grid-template-areas "n n n a" "s m t t", sin order: en `.item .x`,
#                .item .m y .item .t a 11px; `.comodo .item` con 4 áreas
#   letra        #sh-menor y #sh-mayor (button type=button, aria-label = term_letra_menor/mayor)
#                dentro de #shell .sh-cab; JS con torre.sh.letra y torre.letra
#   ayuda        <p class="ayuda discreta"> solo en `teclado` y `adjuntos_ayuda`; .ayuda.discreta
#                con color-mix y sin opacity; #ayuda-adjunto y #ayuda-dictado sin la clase
#   barra        #lado-sep hijo del <aside> de .app: role=separator, aria-orientation=vertical,
#                tabindex=0, aria-controls=lado, aria-label=lado_ancho, aria-valuemin/max/now
#                numéricos y data-texto=term_ancho_valor; CSS var(--lado-ancho,330px);
#                @media(max-width:820px) oculta #lado-sep
#   JS           torre.lado.ancho, function separador( (>=2 usos), aplicarLado en resize,
#                aplicarAncho sin innerWidth-330
#   claves i18n  lado_ancho, term_letra_menor, term_letra_mayor (es y en)
#
#   tests/ajustes-panel.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-ajustes.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export T SRC PYTHONPATH="$SRC"
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-ajustes-inexistente-$$"
export DIXI_TOWER_NOTIFY=0
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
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

cat > "$T/aux/ajustes.py" <<'PY'
import html, re, sys
from collections import Counter
from html.parser import HTMLParser
import panel

VACIOS = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}


class Arbol(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.nodos, self.pila = [], []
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


def arbol(texto):
    a = Arbol()
    a.feed(texto)
    a.close()
    return a


def pag(idioma):
    return arbol(panel.pagina(idioma))


def uno(a, i, idioma):
    r = a.por_id(i)
    assert len(r) == 1, f"[{idioma}] #{i}: {len(r)} apariciones, esperado 1"
    return r[0]


def ancestros(n):
    while n["padre"] is not None:
        n = n["padre"]
        yield n


def clases(n):
    return n["attrs"].get("class", "").split()


def bloque(texto, apertura):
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


def reglas(css, selector):
    """Cuerpos de las reglas cuyo selector (CSS sin espacios) es exactamente `selector`."""
    return [m.group(1) for m in re.finditer(r"(?:^|[}{;])" + re.escape(selector) + r"\{([^{}]*)\}", css)]


def css_min():
    return re.sub(r"\s+", "", panel.CSS)


def caso_lista(idioma):
    panel.ligero = lambda: [{"agente": "agente-con-nombre-largo", "estado": "trabajando", "edad": 5,
                             "motor": "claude", "modelo": "opus", "titulo": "Un título", "tarea": "t"}]
    a = arbol(panel.lista(idioma))
    b = [n for n in a.nodos if n["tag"] == "button" and "item" in clases(n)]
    assert len(b) == 1, f"[{idioma}] se esperaba 1 .item, hay {len(b)}"
    spans = [h for h in b[0]["hijos"] if h["tag"] == "span"]
    assert spans and "n" in clases(spans[0]), f"[{idioma}] el primer <span> de .item no es .n: {[clases(s) for s in spans]}"
    tit = b[0]["attrs"].get("title", "")
    assert "agente-con-nombre-largo" in tit and "Un título" in tit, f"[{idioma}] title no es el texto completo: {tit!r}"
    css = css_min()
    assert 'grid-template-areas:"nnna""smtt"' in css, 'CSS sin grid-template-areas:"n n n a" "s m t t"'
    malos = re.findall(r"\.item\.[a-z]+\{[^{}]*order:", css)
    assert not malos, f"CSS conserva order: en reglas .item .x: {malos}"


def caso_tipos(_):
    css = css_min()
    for sel in (".item.m", ".item.t"):
        assert any("font-size:11px" in r for r in reglas(css, sel)), f"{sel} sin font-size:11px"
    assert any("font-size:12px" in r for r in reglas(css, ".item.s")), ".item .s sin font-size:12px"
    com = [r for r in reglas(css, ".comodo.item") if "grid-template-areas" in r]
    assert com, ".comodo .item sin grid-template-areas"
    areas = re.findall(r'"([^"]+)"', com[0])
    assert len(areas) >= 2 and len(set(" ".join(areas).split())) >= 4, f".comodo .item con menos de 4 áreas: {areas}"


def caso_letra(idioma):
    a = pag(idioma)
    sh = uno(a, "shell", idioma)
    for i, k in (("sh-menor", "term_letra_menor"), ("sh-mayor", "term_letra_mayor")):
        n = uno(a, i, idioma)
        assert n["tag"] == "button" and n["attrs"].get("type") == "button", f"[{idioma}] #{i} no es button type=button"
        assert n["attrs"].get("aria-label") == panel.CAT[idioma][k], f"[{idioma}] #{i} aria-label != {k}"
        cab = [x for x in ancestros(n) if "sh-cab" in clases(x)]
        assert cab and sh in list(ancestros(n)), f"[{idioma}] #{i} no está en #shell .sh-cab"
    js = panel.JS
    assert "torre.sh.letra" in js and "torre.letra" in js, "JS sin torre.sh.letra y torre.letra"
    assert "sh-menor" in js and "sh-mayor" in js, "JS sin manejadores de #sh-menor/#sh-mayor"


def caso_ayuda(idioma):
    a = pag(idioma)
    cat = panel.CAT[idioma]
    ps = [n for n in a.nodos if n["tag"] == "p" and "ayuda" in clases(n)]
    # El texto de cada <p> no se guarda en el árbol: se localiza en el HTML en bruto.
    crudo = panel.pagina(idioma)
    for k in ("teclado", "adjuntos_ayuda"):
        t = html.escape(cat[k])
        m = re.search(r'<p class="([^"]*)"[^>]*>' + re.escape(t) + "</p>", crudo)
        assert m, f"[{idioma}] no se encuentra el <p> de {k}"
        assert "discreta" in m.group(1).split() and "ayuda" in m.group(1).split(), f"[{idioma}] {k} sin clase discreta: {m.group(1)!r}"
    for i in ("ayuda-adjunto", "ayuda-dictado"):
        assert "discreta" not in clases(uno(a, i, idioma)), f"[{idioma}] #{i} no debe llevar discreta"
    css = css_min()
    r = reglas(css, ".ayuda.discreta")
    assert r, "CSS sin .ayuda.discreta"
    assert "color-mix(" in r[0], ".ayuda.discreta sin color-mix"
    assert "opacity" not in r[0], ".ayuda.discreta usa opacity"
    assert "font-size:11px" in r[0], ".ayuda.discreta sin font-size:11px"


def caso_lado(idioma):
    a = pag(idioma)
    s = uno(a, "lado-sep", idioma)
    p = s["padre"]
    assert p and p["tag"] == "aside", f"[{idioma}] #lado-sep no es hijo de un <aside>"
    assert p["padre"] and "app" in clases(p["padre"]), f"[{idioma}] el <aside> de #lado-sep no es hijo de .app"
    at = s["attrs"]
    esperado = {"role": "separator", "aria-orientation": "vertical", "tabindex": "0", "aria-controls": "lado"}
    for k, v in esperado.items():
        assert at.get(k) == v, f"[{idioma}] #lado-sep {k}={at.get(k)!r}, esperado {v!r}"
    assert at.get("aria-label") == panel.CAT[idioma]["lado_ancho"], f"[{idioma}] #lado-sep aria-label != lado_ancho"
    for k in ("aria-valuemin", "aria-valuemax", "aria-valuenow"):
        assert re.fullmatch(r"\d+", at.get(k, "")), f"[{idioma}] #lado-sep {k} no numérico: {at.get(k)!r}"
    assert at.get("data-texto") == panel.CAT[idioma]["term_ancho_valor"], f"[{idioma}] #lado-sep data-texto != term_ancho_valor"
    assert uno(a, "lado", idioma), "sin #lado"
    cuenta = Counter(n["attrs"]["id"] for n in a.nodos if "id" in n["attrs"])
    dup = sorted(i for i, c in cuenta.items() if c > 1)
    assert not dup, f"[{idioma}] ids duplicados: {dup}"
    for i in ("sh-menor", "sh-mayor", "lado-sep"):
        assert cuenta[i] == 1, f"[{idioma}] #{i} aparece {cuenta[i]} veces"


def caso_css(_):
    css = css_min()
    assert "grid-template-columns:var(--lado-ancho,330px)minmax(0,1fr)auto" in css, \
        "CSS sin grid-template-columns:var(--lado-ancho,330px) minmax(0,1fr) auto"
    est = bloques(css, "@media(max-width:820px){")
    assert any("#lado-sep{display:none" in b for b in est), "en max-width:820px #lado-sep no está oculto"


def caso_js(_):
    js = panel.JS
    assert "torre.lado.ancho" in js, "JS sin torre.lado.ancho"
    assert "function separador(" in js, "JS sin function separador("
    assert len(re.findall(r"separador\(", js)) >= 3, "separador( debe definirse y usarse al menos 2 veces (#sh-sep y #lado-sep)"
    assert "aplicarLado" in js, "JS sin aplicarLado"
    res = [m.start() for m in re.finditer(r"addEventListener\('resize'", js)]
    assert res and any("aplicarLado" in js[i:i + 400] for i in res), "el listener de resize no llama a aplicarLado"
    cuerpo = bloque(js, "function aplicarAncho(")
    assert cuerpo is not None, "no existe function aplicarAncho("
    assert not re.search(r"innerWidth-330", re.sub(r"\s+", "", cuerpo)), "aplicarAncho conserva innerWidth-330"


def caso_i18n(_):
    es, en = panel.CAT["es"], panel.CAT["en"]
    assert set(es) == set(en), f"claves distintas: {sorted(set(es) ^ set(en))}"
    for k in ("lado_ancho", "term_letra_menor", "term_letra_mayor"):
        assert k in es and k in en, f"falta la clave {k}"
        assert es[k] != en[k], f"{k}: es y en idénticos"


globals()["caso_" + sys.argv[1]](sys.argv[2] if len(sys.argv) > 2 else None)
PY
caso() { (cd "$SRC" && python3 -B "$T/aux/ajustes.py" "$@"); }

echo "Lista"
for i in es en; do
  debe "1. [$i] .n primer span, title completo, rejilla n n n a / s m t t, sin order:" "caso lista $i"
done
debe "2. .m y .t a 11px, .s a 12px; .comodo .item con 4 áreas" "caso tipos"

echo "Terminal lateral y ayuda"
for i in es en; do
  debe "3. [$i] #sh-menor y #sh-mayor en .sh-cab con aria-label; JS con torre.sh.letra" "caso letra $i"
  debe "4. [$i] ayudas fijas discretas; #ayuda-adjunto y #ayuda-dictado sin cambios" "caso ayuda $i"
done

echo "Barra de agentes"
for i in es en; do
  debe "5. [$i] #lado-sep: separador accesible hijo del aside de .app; ids únicos" "caso lado $i"
done
debe "6. CSS: var(--lado-ancho,330px) y #lado-sep oculto en max-width:820px" "caso css"
debe "7. JS: torre.lado.ancho, separador() compartido, aplicarLado en resize, aplicarAncho sin 330 fijo" "caso js"
debe "8. claves i18n nuevas en es y en, mismas claves" "caso i18n"

echo
echo "$aciertos ok, $fallos con fallos"
[ "$fallos" -eq 0 ]
