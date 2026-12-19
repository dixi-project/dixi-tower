"""Pruebas del sitio publico estatico de Dixi Tower (PR1, criterios 1-20 y 22).

    python3 -m unittest discover -s tests/sitio

Construyen el sitio con `python3 site/build.py --out <tmp>` y lo inspeccionan
solo con la biblioteca estandar. Si `site/build.py` no existe o falla, cada
prueba falla con un mensaje claro (no hay skip ni error de import).

Enlaces externos (HEAD): solo con SITIO_ENLACES_EXTERNOS=1.
Los criterios 21 y 23 (comparativa) son del PR2.

CONTRATO que fija este archivo (ver el informe del tester):
  - Salida: index.html, es/index.html, en/index.html, 404.html, sitemap.xml,
    robots.txt, CNAME, assets/...
  - URLs canonicas con barra final: {base}/, {base}/es/, {base}/en/.
  - `site/sitio.json`: base_url (sin barra final), idiomas, idioma_por_defecto,
    og_locale.
  - `site/locales/{es,en}.json`: claves con puntos (plano o anidado).
  - Marcadores `{{t:clave}}`, `{{v:var}}`, `{{h:bloque}}` en `site/plantillas/**`.
"""
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import urllib.request
import xml.etree.ElementTree as ET
from html.parser import HTMLParser
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SITE = REPO / "site"
BUILD = SITE / "build.py"
SITIO_JSON = json.loads((SITE / "sitio.json").read_text(encoding="utf-8"))
IDIOMAS = tuple(SITIO_JSON["idiomas"])
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link",
        "meta", "param", "source", "track", "wbr"}
RAW = {"script", "style"}

# Textos identicos permitidos entre idiomas: nombres propios, comandos, URLs.
NOMBRES_PROPIOS = {
    "dixi", "tower", "project", "claude", "code", "codex", "python", "tmux",
    "git", "github", "pypi", "mit", "wsl2", "macos", "linux", "windows",
    "docker", "español", "english", "português", "français", "deutsch",
    "es", "en", "pt", "fr", "de", "changelog", "readme",
    "license", "uv", "pipx", "dixi-tower", "openai", "anthropic",
}
PREFIJOS_COMANDO = ("uv ", "pipx ", "dixi-tower ", "git ", "tmux ", "pip ", "brew ",
                    "python", "http://", "https://", "$ ")


def permitido_identico(texto):
    """True si un texto puede ser identico en es y en."""
    t = " ".join(texto.split())
    if not re.search(r"[^\W\d_]", t):
        return True
    if t.startswith(PREFIJOS_COMANDO):
        return True
    if re.fullmatch(r"\S+@\S+", t):
        return True
    palabras = re.findall(r"[^\W\d_][\w.-]*", t.lower())
    return all(p in NOMBRES_PROPIOS for p in palabras)


# --------------------------------------------------------------------------
# Analisis de HTML
# --------------------------------------------------------------------------
class Nodo:
    def __init__(self, tag, attrs=None, padre=None):
        self.tag = tag
        self.attrs = attrs or {}
        self.padre = padre
        self.hijos = []
        self.texto = ""  # solo para "#text"

    def recorrer(self):
        yield self
        for h in self.hijos:
            yield from h.recorrer()

    def buscar(self, tag=None, **attrs):
        for n in self.recorrer():
            if tag and n.tag != tag:
                continue
            if all(n.attrs.get(k.replace("_", "-")) == v for k, v in attrs.items()):
                yield n

    def clases(self):
        return set(self.attrs.get("class", "").split())

    def texto_visible(self):
        partes = []

        def rec(n):
            if n.tag == "#text":
                partes.append(n.texto)
            elif n.tag not in RAW and n.tag != "noscript":
                for h in n.hijos:
                    rec(h)
        rec(self)
        return " ".join(" ".join(partes).split())

    def texto_crudo(self):
        return "".join(h.texto for h in self.hijos if h.tag == "#text")


class Doc(HTMLParser):
    """Analiza una pagina y registra errores de buena formacion."""

    def __init__(self, fuente):
        super().__init__(convert_charrefs=True)
        self.errores = []
        self.doctype = None
        self.raiz = Nodo("#raiz")
        self._pila = [self.raiz]
        self.feed(fuente)
        self.close()
        abiertas = [n.tag for n in self._pila[1:]]
        if abiertas:
            self.errores.append("etiquetas sin cerrar: %s" % abiertas)
        self.fuente = fuente

    def handle_decl(self, decl):
        self.doctype = decl

    def handle_starttag(self, tag, attrs):
        d = {k: (v if v is not None else "") for k, v in attrs}
        n = Nodo(tag, d, self._pila[-1])
        self._pila[-1].hijos.append(n)
        if tag not in VOID:
            self._pila.append(n)

    def handle_startendtag(self, tag, attrs):
        if tag not in VOID:
            self.errores.append("autocierre en elemento no vacio: <%s/>" % tag)
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        if len(self._pila) > 1 and self._pila[-1].tag == tag:
            self._pila.pop()
        else:
            self.errores.append("cierre inesperado </%s> (abierto: %s)" % (
                tag, self._pila[-1].tag))
            # recuperar si la etiqueta esta abierta mas arriba
            for i in range(len(self._pila) - 1, 0, -1):
                if self._pila[i].tag == tag:
                    del self._pila[i:]
                    break

    def handle_data(self, data):
        if not data:
            return
        n = Nodo("#text", padre=self._pila[-1])
        n.texto = data
        self._pila[-1].hijos.append(n)

    # consultas
    def todos(self, tag=None, **attrs):
        return list(self.raiz.buscar(tag, **attrs))

    def uno(self, tag, **attrs):
        r = self.todos(tag, **attrs)
        return r[0] if r else None

    def metas(self, **attrs):
        return [n.attrs.get("content", "") for n in self.todos("meta", **attrs)]

    def meta1(self, **attrs):
        r = self.metas(**attrs)
        return r[0] if r else None

    def enlaces(self, rel):
        return [n for n in self.todos("link") if rel in n.attrs.get("rel", "").split()]

    def alternates(self):
        return {n.attrs.get("hreflang"): n.attrs.get("href") for n in self.enlaces("alternate")
                if n.attrs.get("hreflang")}

    def canonical(self):
        c = self.enlaces("canonical")
        return c[0].attrs.get("href") if c else None

    def titulo(self):
        t = self.uno("title")
        return t.texto_crudo().strip() if t else None

    def ids(self):
        return [n.attrs["id"] for n in self.raiz.recorrer() if "id" in n.attrs]

    def scripts(self):
        return self.todos("script")

    def estilos(self):
        return self.todos("style")

    def texto_cuerpo(self):
        b = self.uno("body")
        return b.texto_visible() if b else ""

    def nodos_texto(self):
        """Nodos de texto visibles del body (normalizados, sin vacios)."""
        res = []
        b = self.uno("body")
        if not b:
            return res

        def rec(n):
            if n.tag == "#text":
                t = " ".join(n.texto.split())
                if t:
                    res.append(t)
            elif n.tag not in RAW and n.tag != "noscript":
                for h in n.hijos:
                    rec(h)
        rec(b)
        return res


# --------------------------------------------------------------------------
# Utilidades
# --------------------------------------------------------------------------
def version_paquete():
    src = (REPO / "src" / "dixi_tower" / "__init__.py").read_text(encoding="utf-8")
    return re.search(r'__version__\s*=\s*"([^"]+)"', src).group(1)


def aplanar(d, prefijo=""):
    res = {}
    for k, v in d.items():
        clave = prefijo + k
        if isinstance(v, dict):
            res.update(aplanar(v, clave + "."))
        else:
            res[clave] = v
    return res


def cargar_catalogo(idioma):
    datos = json.loads((SITE / "locales" / ("%s.json" % idioma)).read_text(encoding="utf-8"))
    return aplanar(datos)


def construir(destino, *extra, cwd=None, raiz_repo=None):
    r = subprocess.run(
        [sys.executable, str((raiz_repo or REPO) / "site" / "build.py"),
         "--out", str(destino), *extra],
        cwd=str(cwd or raiz_repo or REPO), capture_output=True, text=True, timeout=180)
    return r


def hash_arbol(raiz):
    h = hashlib.sha256()
    for p in sorted(Path(raiz).rglob("*")):
        if p.is_file():
            h.update(str(p.relative_to(raiz)).encode())
            h.update(b"\0")
            h.update(hashlib.sha256(p.read_bytes()).digest())
    return h.hexdigest()


def luminancia(hexcolor):
    h = hexcolor.strip().lstrip("#")
    if len(h) == 3:
        h = "".join(c * 2 for c in h)
    canales = []
    for i in (0, 2, 4):
        c = int(h[i:i + 2], 16) / 255
        canales.append(c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4)
    return 0.2126 * canales[0] + 0.7152 * canales[1] + 0.0722 * canales[2]


def contraste(a, b):
    la, lb = luminancia(a), luminancia(b)
    if la < lb:
        la, lb = lb, la
    return (la + 0.05) / (lb + 0.05)


def bloque_llaves(css, abre):
    """Contenido entre las llaves que abre la posicion `abre` (el indice de '{')."""
    nivel = 0
    for i in range(abre, len(css)):
        if css[i] == "{":
            nivel += 1
        elif css[i] == "}":
            nivel -= 1
            if nivel == 0:
                return css[abre + 1:i], i
    raise ValueError("llaves sin cerrar")


def variables_css(css):
    """(claro, oscuro) con las variables de :root y del bloque prefers-color-scheme: dark."""
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    oscuro = {}
    m = re.search(r"@media\s*\(\s*prefers-color-scheme\s*:\s*dark\s*\)\s*\{", css)
    sin_oscuro = css
    if m:
        interior, fin = bloque_llaves(css, m.end() - 1)
        sin_oscuro = css[:m.start()] + css[fin + 1:]
        r = re.search(r":root\s*\{", interior)
        if r:
            cuerpo, _ = bloque_llaves(interior, r.end() - 1)
            oscuro = dict(re.findall(r"(--[\w-]+)\s*:\s*([^;}]+)", cuerpo))
    claro = {}
    r = re.search(r":root\s*\{", sin_oscuro)
    if r:
        cuerpo, _ = bloque_llaves(sin_oscuro, r.end() - 1)
        claro = dict(re.findall(r"(--[\w-]+)\s*:\s*([^;}]+)", cuerpo))
    limpiar = lambda d: {k: v.strip() for k, v in d.items()}
    return limpiar(claro), limpiar(oscuro)


# --------------------------------------------------------------------------
class SitioTest(unittest.TestCase):
    error = None
    dist = None
    dist2 = None
    docs = {}

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="sitio-test-"))
        cls.docs = {}
        if not BUILD.is_file():
            cls.error = "site/build.py no existe todavia (el sitio aun no esta construido)"
            return
        try:
            cls.sitio_json = json.loads((SITE / "sitio.json").read_text(encoding="utf-8"))
        except Exception as e:  # noqa: BLE001
            cls.error = "site/sitio.json ilegible: %s" % e
            return
        cls.base = cls.sitio_json.get("base_url", "")
        cls.dist = cls.tmp / "a"
        cls.dist2 = cls.tmp / "b"
        for destino in (cls.dist, cls.dist2):
            r = construir(destino)
            if r.returncode != 0:
                cls.error = "build.py fallo (%s): %s" % (r.returncode, (r.stderr or r.stdout)[-800:])
                return

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def setUp(self):
        if self.error:
            self.fail(self.error)

    # helpers ---------------------------------------------------------------
    def doc(self, rel):
        if rel not in self.docs:
            ruta = self.dist / rel
            self.assertTrue(ruta.is_file(), "falta %s en la salida" % rel)
            self.docs[rel] = Doc(ruta.read_text(encoding="utf-8"))
        return self.docs[rel]

    def paginas_idioma(self):
        return {i: self.doc("%s/index.html" % i) for i in IDIOMAS}

    def todas_html(self):
        return sorted(p.relative_to(self.dist).as_posix() for p in self.dist.rglob("*.html"))

    def url(self, idioma=None):
        return "%s/%s/" % (self.base, idioma) if idioma else "%s/" % self.base

    def css_de(self, doc):
        estilos = doc.estilos()
        self.assertEqual(len(estilos), 1, "debe haber exactamente un <style> incrustado")
        return estilos[0].texto_crudo()

    # ---- sitio.json -------------------------------------------------------
    def test_sitio_json_contrato(self):
        s = self.sitio_json
        self.assertEqual(s["base_url"], "https://dixi-tower.dixi-project.com")
        self.assertEqual(list(s["idiomas"])[:2], ["es", "en"])
        self.assertEqual(s["idioma_por_defecto"], "en")
        self.assertEqual(set(s["og_locale"]), set(s["idiomas"]))
        self.assertEqual(s["og_locale"]["es"], "es_ES")
        self.assertEqual(s["og_locale"]["en"], "en_US")

    # ---- 1. lang + equivalente --------------------------------------------
    def test_c01_html_lang_y_equivalentes(self):
        for i, d in self.paginas_idioma().items():
            self.assertEqual(d.uno("html").attrs.get("lang"), i)
            alt = d.alternates()
            for otro in IDIOMAS:
                self.assertIn(otro, alt, "%s sin equivalente %s" % (i, otro))
        for rel in ("index.html", "404.html"):
            self.assertTrue(self.doc(rel).uno("html").attrs.get("lang"), "%s sin lang" % rel)

    # ---- 2. raiz ----------------------------------------------------------
    def test_c02_raiz_estatica(self):
        d = self.doc("index.html")
        crudo = d.fuente
        self.assertIsNone(d.canonical(), "la raiz no lleva canonical a un idioma")
        self.assertFalse(d.todos("h1") or d.todos("h2") or d.todos("img") or d.todos("main"),
                         "la raiz no debe tener contenido de producto")
        self.assertLessEqual(len(d.texto_cuerpo()), 400, "cuerpo de la raiz minimo")
        m = re.search(r"<noscript>(.*?)</noscript>", crudo, re.S | re.I)
        self.assertIsNotNone(m, "falta <noscript>")
        self.assertRegex(m.group(1),
                         r'<meta\s+http-equiv="refresh"\s+content="0;\s*url=/en/"\s*/?>')
        enlaces = {}
        for a in d.todos("a"):
            if a.attrs.get("hreflang"):
                enlaces[a.attrs["hreflang"]] = a
        for i in IDIOMAS:
            self.assertIn(i, enlaces, "falta enlace a /%s/" % i)
            self.assertEqual(enlaces[i].attrs.get("lang"), i)
            self.assertIn(enlaces[i].attrs.get("href"), ("/%s/" % i, self.url(i)))
        scripts = [s for s in d.scripts() if s.attrs.get("type", "") != "application/ld+json"]
        self.assertEqual(len(scripts), 1, "un unico script en la raiz")
        js = scripts[0].texto_crudo()
        self.assertNotIn("src", scripts[0].attrs)
        self.assertLessEqual(js.count("\n"), 25, "el script de la raiz es corto")
        self.assertIn("navigator.languages", js)
        self.assertIn("location.replace", js)
        for prohibido in ("localStorage", "sessionStorage", "document.cookie"):
            self.assertNotIn(prohibido, crudo)

    def test_c02_raiz_deteccion_ejecutada(self):
        node = shutil.which("node")
        if not node:
            self.fail("node no disponible: no se puede ejecutar el script de la raiz")
        d = self.doc("index.html")
        js = [s for s in d.scripts() if s.attrs.get("type", "") != "application/ld+json"][0].texto_crudo()
        casos = [
            (["es-MX", "en"], "/es/"), (["fr-FR", "es"], "/fr/"), (["en-GB", "es"], "/en/"),
            (["pt-BR", "es-AR"], "/pt/"), (["de-DE", "fr"], "/de/"), ([], "/en/"),
            (["ES"], "/es/"),
        ]
        runner = (
            "const vm=require('vm');const [js,langs]=[process.argv[1],JSON.parse(process.argv[2])];"
            "let out=null;const ctx={navigator:{languages:langs,language:langs[0]},"
            "location:{replace:u=>{out=u},assign:u=>{out=u},href:'/',pathname:'/',hash:'',search:''},"
            "document:{documentElement:{lang:''}}};ctx.window=ctx;ctx.self=ctx;"
            "vm.createContext(ctx);vm.runInContext(js,ctx);console.log(JSON.stringify(out));"
        )
        for langs, esperado in casos:
            r = subprocess.run([node, "-e", runner, js, json.dumps(langs)],
                               capture_output=True, text=True, timeout=30)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(json.loads(r.stdout.strip()), esperado, "languages=%s" % langs)

    # ---- 3. hreflang ------------------------------------------------------
    def test_c03_hreflang_absolutos_reciprocos(self):
        esperado = {i: self.url(i) for i in IDIOMAS}
        esperado["x-default"] = self.url()
        for rel in ("index.html",) + tuple("%s/index.html" % i for i in IDIOMAS):
            self.assertEqual(self.doc(rel).alternates(), esperado, rel)
        # reciprocidad: el alternate de un idioma es el canonical de esa pagina
        pags = self.paginas_idioma()
        for i, d in pags.items():
            for otro in IDIOMAS:
                self.assertEqual(d.alternates()[otro], pags[otro].canonical())

    # ---- 4. canonical -----------------------------------------------------
    def test_c04_canonical_propio(self):
        for i, d in self.paginas_idioma().items():
            self.assertEqual(d.canonical(), self.url(i))
            self.assertEqual(len(d.enlaces("canonical")), 1)

    # ---- 5. titulos y descripciones --------------------------------------
    def test_c05_titulo_y_descripcion(self):
        titulos, descs = [], []
        for i, d in self.paginas_idioma().items():
            t = d.titulo()
            desc = d.meta1(name="description")
            self.assertTrue(t, "title vacio en %s" % i)
            self.assertTrue(desc, "description vacia en %s" % i)
            self.assertLessEqual(len(t), 65, t)
            self.assertTrue(70 <= len(desc) <= 165, "description %s: %d" % (i, len(desc)))
            titulos.append(t)
            descs.append(desc)
        self.assertEqual(len(set(titulos)), len(IDIOMAS))
        self.assertEqual(len(set(descs)), len(IDIOMAS))
        self.assertTrue(self.doc("index.html").titulo())
        self.assertNotIn(self.doc("index.html").titulo(), titulos)

    # ---- 6. Open Graph ----------------------------------------------------
    def test_c06_open_graph(self):
        og = self.sitio_json["og_locale"]
        for i, d in self.paginas_idioma().items():
            self.assertEqual(d.meta1(property="og:locale"), og[i])
            self.assertEqual(set(d.metas(property="og:locale:alternate")),
                             {og[x] for x in IDIOMAS if x != i})
            self.assertEqual(len(d.metas(property="og:locale:alternate")), len(IDIOMAS) - 1)
            self.assertEqual(d.meta1(property="og:title"), d.titulo())
            self.assertEqual(d.meta1(property="og:description"), d.meta1(name="description"))
            self.assertEqual(d.meta1(property="og:url"), self.url(i))
            self.assertEqual(d.meta1(property="og:type"), "website")
            img = d.meta1(property="og:image")
            self.assertTrue(img and img.startswith(self.base + "/"), img)
            self.assertTrue((self.dist / img[len(self.base) + 1:]).is_file(), "og:image no existe: %s" % img)
            self.assertTrue((d.meta1(property="og:image:width") or "").isdigit())
            self.assertTrue((d.meta1(property="og:image:height") or "").isdigit())
            self.assertTrue(d.meta1(property="og:image:alt"))
            self.assertIn(d.meta1(name="twitter:card"), ("summary", "summary_large_image"))

    # ---- 7. JSON-LD -------------------------------------------------------
    def test_c07_json_ld(self):
        ver = version_paquete()
        vistos = {}
        for i, d in self.paginas_idioma().items():
            bloques = [s for s in d.scripts() if s.attrs.get("type") == "application/ld+json"]
            self.assertEqual(len(bloques), 1)
            ld = json.loads(bloques[0].texto_crudo())
            self.assertIn(ld.get("@context"), ("https://schema.org", "https://schema.org/", "http://schema.org"))
            self.assertEqual(ld["@type"], "SoftwareApplication")
            self.assertTrue(ld["name"])
            self.assertTrue(ld["description"])
            self.assertEqual(ld["inLanguage"], i)
            self.assertEqual(ld["url"], self.url(i))
            self.assertEqual(ld["applicationCategory"], "DeveloperApplication")
            for so in ("macOS", "Linux", "Windows"):
                self.assertIn(so, str(ld["operatingSystem"]))
            self.assertEqual(ld["offers"]["@type"], "Offer")
            self.assertEqual(ld["offers"]["price"], "0")
            self.assertEqual(ld["offers"]["priceCurrency"], "USD")
            self.assertEqual(ld["license"], "https://opensource.org/licenses/MIT")
            self.assertEqual(ld["downloadUrl"], "https://pypi.org/project/dixi-tower/")
            self.assertEqual(ld["softwareVersion"], ver)
            sa = ld["sameAs"] if isinstance(ld["sameAs"], list) else [ld["sameAs"]]
            self.assertIn("https://github.com/dixi-project/dixi-tower", sa)
            vistos[i] = ld["description"]
        self.assertEqual(len(set(vistos.values())), len(IDIOMAS), "description JSON-LD debe estar traducida")

    # ---- 8. sitemap y robots ----------------------------------------------
    def test_c08_sitemap_y_robots(self):
        ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9", "x": "http://www.w3.org/1999/xhtml"}
        arbol = ET.parse(self.dist / "sitemap.xml").getroot()
        urls = arbol.findall("s:url", ns)
        por_loc = {u.find("s:loc", ns).text: u for u in urls}
        self.assertTrue({self.url(i) for i in IDIOMAS} <= set(por_loc), "todas las portadas deben estar")
        esperado = {i: self.url(i) for i in IDIOMAS}
        esperado["x-default"] = self.url()
        for loc in (self.url(i) for i in IDIOMAS):
            links = {l.get("hreflang"): l.get("href") for l in por_loc[loc].findall("x:link", ns)
                     if l.get("rel") == "alternate"}
            self.assertEqual(links, esperado)
        for loc, u in por_loc.items():
            links = {l.get("hreflang"): l.get("href") for l in u.findall("x:link", ns)
                     if l.get("rel") == "alternate"}
            self.assertEqual(set(links), set(IDIOMAS) | {"x-default"}, loc)
            self.assertIn(loc, links.values(), "cada URL se incluye entre sus alternates")
            self.assertIsNone(u.find("s:lastmod", ns), "sin lastmod (reproducible)")
        robots = (self.dist / "robots.txt").read_text(encoding="utf-8")
        self.assertIn("Sitemap: %s/sitemap.xml" % self.base, robots)
        self.assertRegex(robots, r"(?mi)^User-agent:\s*\*")
        self.assertEqual((self.dist / "CNAME").read_text(encoding="utf-8").strip(),
                         "dixi-tower.dixi-project.com")

    def test_base_url_parametrizable(self):
        otro = self.tmp / "otra-base"
        r = construir(otro, "--base-url", "https://example.test")
        self.assertEqual(r.returncode, 0, r.stderr)
        d = Doc((otro / "es" / "index.html").read_text(encoding="utf-8"))
        self.assertEqual(d.canonical(), "https://example.test/es/")
        self.assertNotIn("dixi-tower.dixi-project.com", d.fuente)
        self.assertIn("https://example.test/es/", (otro / "sitemap.xml").read_text(encoding="utf-8"))

    # ---- 9. sin JS en paginas de idioma ------------------------------------
    def test_c09_sin_js_en_paginas_de_idioma(self):
        for i, d in self.paginas_idioma().items():
            for s in d.scripts():
                self.assertEqual(s.attrs.get("type"), "application/ld+json",
                                 "solo JSON-LD permitido en /%s/" % i)
            for n in d.raiz.recorrer():
                for a in n.attrs:
                    self.assertFalse(a.startswith("on"), "atributo de evento %s" % a)
                    self.assertNotIn("javascript:", n.attrs[a].lower())
            self.assertGreater(len(d.texto_cuerpo()), 1500, "el contenido va en el HTML servido")

    # ---- 10. catalogos ----------------------------------------------------
    def test_c10_catalogos_mismas_claves_sin_vacios(self):
        es, en = cargar_catalogo("es"), cargar_catalogo("en")
        self.assertEqual(sorted(es), sorted(en), "es.json y en.json deben tener las mismas claves")
        for nombre, cat in (("es", es), ("en", en)):
            for k, v in cat.items():
                self.assertIsInstance(v, str, "%s:%s" % (nombre, k))
                self.assertTrue(v.strip(), "valor vacio %s:%s" % (nombre, k))

    def _plantillas(self):
        archivos = sorted((SITE / "plantillas").rglob("*.html"))
        self.assertTrue(archivos, "site/plantillas/*.html")
        return archivos

    def test_c10_toda_clave_usada_existe_y_se_usa(self):
        es = cargar_catalogo("es")
        usadas = set()
        for p in self._plantillas():
            usadas |= set(re.findall(r"\{\{t:([^}\s]+)\}\}", p.read_text(encoding="utf-8")))
        # claves dinamicas: deben aparecer literalmente en data/*.json, sitio.json o build.py
        otros = ""
        for p in list((SITE / "data").glob("*.json")) + [SITE / "sitio.json", BUILD]:
            otros += p.read_text(encoding="utf-8")
        faltan = sorted(k for k in usadas if k not in es)
        self.assertEqual(faltan, [], "claves usadas en plantillas y ausentes del catalogo")
        sin_uso = sorted(k for k in es if k not in usadas and k not in otros)
        self.assertEqual(sin_uso, [], "claves del catalogo que no se usan")

    def test_c10_clave_inexistente_rompe_el_build(self):
        repo = self.tmp / "copia"
        (repo / "src" / "dixi_tower").mkdir(parents=True)
        shutil.copy(REPO / "src" / "dixi_tower" / "__init__.py", repo / "src" / "dixi_tower")
        shutil.copytree(SITE, repo / "site", ignore=shutil.ignore_patterns("_dist", "__pycache__"))
        ok = construir(repo / "salida-ok", raiz_repo=repo)
        self.assertEqual(ok.returncode, 0, "la copia sin tocar debe construir: %s" % ok.stderr[-400:])
        inicio = repo / "site" / "plantillas" / "inicio.html"
        inicio.write_text(inicio.read_text(encoding="utf-8") + "\n<p>{{t:no.existe.esta.clave}}</p>\n",
                          encoding="utf-8")
        mal = construir(repo / "salida-mal", raiz_repo=repo)
        self.assertNotEqual(mal.returncode, 0, "clave inexistente debe hacer fallar el build")
        self.assertIn("no.existe.esta.clave", mal.stderr + mal.stdout)

    # ---- 11. plantillas sin texto suelto ----------------------------------
    def test_c11_plantillas_sin_texto_suelto(self):
        class P(HTMLParser):
            def __init__(s):
                super().__init__(convert_charrefs=True)
                s.pila = []
                s.sueltos = []

            def handle_starttag(s, tag, attrs):
                if tag not in VOID:
                    s.pila.append(tag)
                for k, v in attrs:
                    if k in ("alt", "title", "aria-label") and v:
                        resto = re.sub(r"\{\{[^}]*\}\}", "", v).replace("Dixi Tower", "")
                        if re.search(r"[^\W\d_]", resto):
                            s.sueltos.append("%s=%r" % (k, v))

            def handle_endtag(s, tag):
                if tag in s.pila:
                    while s.pila and s.pila.pop() != tag:
                        pass

            def handle_data(s, data):
                if any(t in ("script", "style") for t in s.pila):
                    return
                resto = re.sub(r"\{\{[^}]*\}\}", "", data).replace("Dixi Tower", "")
                if re.search(r"[^\W\d_]", resto):
                    s.sueltos.append(data.strip())

        for p in self._plantillas():
            parser = P()
            parser.feed(p.read_text(encoding="utf-8"))
            self.assertEqual(parser.sueltos, [], "texto suelto en %s" % p.relative_to(SITE))

    # ---- 12. sin texto de un idioma en el otro ----------------------------
    def test_c12_sin_mezcla_de_idiomas(self):
        pags = self.paginas_idioma()
        nodos = {i: set(pags[i].nodos_texto()) for i in IDIOMAS}
        pares = [(a, b) for a in IDIOMAS for b in IDIOMAS if a < b]
        for a, b in pares:
            for t in sorted(nodos[a] & nodos[b]):
                self.assertTrue(permitido_identico(t), "texto identico en %s y %s no permitido: %r" % (a, b, t))
        completo = {
            i: " ".join(pags[i].nodos_texto() + [pags[i].titulo() or "", pags[i].meta1(name="description") or ""])
            for i in IDIOMAS
        }
        cats = {i: cargar_catalogo(i) for i in IDIOMAS}
        for i in IDIOMAS:
            for otro in IDIOMAS:
                if otro == i:
                    continue
                for k, v in cats[i].items():
                    plano = " ".join(v.replace("`", "").split())
                    if len(plano.split()) < 3 or permitido_identico(plano):
                        continue
                    self.assertNotIn(plano, completo[otro], "texto de %s (%s) aparece en la pagina %s" % (i, k, otro))
                    if cats[otro].get(k) == v:
                        self.fail("la clave %s es identica en %s y %s: %r" % (k, i, otro, v))

    # ---- 13. reproducibilidad ---------------------------------------------
    def test_c13_build_reproducible(self):
        self.assertEqual(hash_arbol(self.dist), hash_arbol(self.dist2))
        self.assertGreater(len(list(self.dist.rglob("*"))), 8)

    # ---- 14. enlaces internos y anclas ------------------------------------
    def _destino(self, rel_pagina, href):
        """Ruta en dist para un enlace interno, o None si es externo."""
        href = href.strip()
        if href.startswith(self.base):
            href = href[len(self.base):] or "/"
        if re.match(r"^([a-z][a-z0-9+.-]*:|//)", href, re.I):
            return None
        sin = href.split("#")[0].split("?")[0]
        if not sin:
            return Path(rel_pagina)
        if sin.startswith("/"):
            p = Path(sin.lstrip("/"))
        else:
            p = (Path(rel_pagina).parent / sin)
        if sin.endswith("/") or (self.dist / p).is_dir():
            p = p / "index.html"
        return p

    def _referencias(self, doc):
        for n in doc.raiz.recorrer():
            if n.tag in ("a", "link", "area") and "href" in n.attrs:
                yield n.attrs["href"]
            if n.tag in ("img", "source", "script", "iframe", "video", "audio") and "src" in n.attrs:
                yield n.attrs["src"]
            for cand in re.split(r"\s*,\s*", n.attrs.get("srcset", "")):
                if cand.strip():
                    yield cand.split()[0]

    def test_c14_enlaces_internos_y_anclas(self):
        for rel in self.todas_html():
            doc = self.doc(rel)
            ids_pagina = set(doc.ids())
            for href in self._referencias(doc):
                if not href or href == "#":
                    continue
                destino = self._destino(rel, href)
                if destino is None:
                    continue
                self.assertTrue((self.dist / destino).is_file(), "%s: enlace roto %s" % (rel, href))
                if "#" in href:
                    frag = href.split("#", 1)[1]
                    if not frag:
                        continue
                    objetivo = ids_pagina if destino == Path(rel) else (
                        set(self.doc(destino.as_posix()).ids()) if destino.suffix == ".html" else None)
                    if objetivo is not None:
                        self.assertIn(frag, objetivo, "%s: ancla inexistente %s" % (rel, href))

    def test_c14_enlaces_a_github_existen_en_el_repo(self):
        patron = re.compile(r"^https://github\.com/dixi-project/dixi-tower/blob/main/([^#?]+)")
        vistos = {i: set() for i in IDIOMAS}
        for i, d in self.paginas_idioma().items():
            for a in d.todos("a"):
                m = patron.match(a.attrs.get("href", ""))
                if m:
                    vistos[i].add(m.group(1))
                    self.assertTrue((REPO / m.group(1)).exists(), "no existe en el repo: %s" % m.group(1))
        for i in IDIOMAS:
            for ruta in SITIO_JSON["docs"][i].values():
                self.assertIn(ruta, vistos[i], "/%s/ debe enlazar %s" % (i, ruta))
        for i in IDIOMAS:
            for ruta in ("CHANGELOG.md", "ROADMAP.md", "LICENSE"):
                self.assertIn(ruta, vistos[i], "/%s/ debe enlazar %s" % (i, ruta))

    def test_pr1_sin_enlace_a_comparativa_si_no_hay_datos(self):
        if (SITE / "data" / "comparativa.json").exists():
            return
        for rel in self.todas_html():
            for href in self._referencias(self.doc(rel)):
                self.assertNotRegex(href, r"comparativa|comparison", "%s enlaza una comparativa sin datos" % rel)

    @unittest.skipUnless(os.environ.get("SITIO_ENLACES_EXTERNOS") == "1",
                         "SITIO_ENLACES_EXTERNOS=1 para comprobar enlaces externos")
    def test_c14_enlaces_externos_responden(self):
        externos = set()
        for rel in self.todas_html():
            for a in self.doc(rel).todos("a"):
                h = a.attrs.get("href", "")
                if h.startswith("http") and not h.startswith(self.base):
                    externos.add(h.split("#")[0])
        for url in sorted(externos):
            req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "dixi-tower-sitio-test"})
            with urllib.request.urlopen(req, timeout=20) as r:
                self.assertLess(r.status, 400, url)

    # ---- 15. sin recursos externos ----------------------------------------
    def test_c15_sin_recursos_externos(self):
        ext = re.compile(r"^(https?:)?//", re.I)
        for rel in self.todas_html():
            d = self.doc(rel)
            for n in d.raiz.recorrer():
                if n.tag == "#text":
                    continue
                for a in ("src", "poster", "data", "action"):
                    self.assertFalse(ext.match(n.attrs.get(a, "")), "%s: <%s %s> externo" % (rel, n.tag, a))
                for cand in re.split(r"\s*,\s*", n.attrs.get("srcset", "")):
                    self.assertFalse(ext.match(cand.strip()), "%s: srcset externo" % rel)
                if n.tag == "link":
                    rels = set(n.attrs.get("rel", "").split())
                    if rels - {"canonical", "alternate"}:
                        self.assertFalse(ext.match(n.attrs.get("href", "")), "%s: <link> externo" % rel)
                if n.tag in ("iframe", "object", "embed", "form", "video", "audio"):
                    self.fail("%s: elemento no permitido <%s>" % (rel, n.tag))
            for st in d.estilos():
                css = st.texto_crudo()
                self.assertNotIn("@import", css)
                self.assertFalse(re.search(r"url\(\s*['\"]?(https?:)?//", css), "%s: url() externo en CSS" % rel)
                self.assertNotIn("@font-face", css, "sin fuentes: pila del sistema")
            self.assertFalse([n for n in d.todos("meta") if n.attrs.get("http-equiv", "").lower() == "refresh"
                              and ext.search(re.sub(r"^[^;]*;\s*url=", "", n.attrs.get("content", "")))])

    # ---- 16. pesos e imagenes ---------------------------------------------
    def test_c16_pesos(self):
        comparativa = {sal for pag in SITIO_JSON["paginas"] if pag["id"] == "comparativa"
                       for sal in pag["salida"].values()}
        for rel in self.todas_html():
            tope = 80 * 1024 if str(rel) in comparativa else 60 * 1024
            self.assertLessEqual((self.dist / rel).stat().st_size, tope, rel)
        for i, d in self.paginas_idioma().items():
            self.assertLessEqual(len(self.css_de(d).encode("utf-8")), 12 * 1024, "CSS de /%s/" % i)
        for w in self.dist.rglob("*.webp"):
            self.assertLessEqual(w.stat().st_size, 120 * 1024, w.name)
        for i, d in self.paginas_idioma().items():
            rel = "%s/index.html" % i
            total = (self.dist / rel).stat().st_size
            for img in d.todos("img"):
                cands = [img.attrs.get("src", "")]
                if img.padre is not None and img.padre.tag == "picture":
                    for s in img.padre.hijos:
                        if s.tag == "source":
                            cands += [c.split()[0] for c in re.split(r"\s*,\s*", s.attrs.get("srcset", "")) if c.strip()]
                pesos = []
                for c in cands:
                    dest = self._destino(rel, c)
                    if dest is not None and (self.dist / dest).is_file():
                        pesos.append((self.dist / dest).stat().st_size)
                total += max(pesos) if pesos else 0
            self.assertLessEqual(total, 350 * 1024, "pagina + imagenes de /%s/ = %d B" % (i, total))

    def test_c16_imagenes_con_dimensiones_y_alt_del_catalogo(self):
        for i, d in self.paginas_idioma().items():
            imgs = d.todos("img")
            self.assertTrue(imgs, "/%s/ debe tener al menos la captura" % i)
            valores = {" ".join(v.replace("`", "").split()) for v in cargar_catalogo(i).values()}
            for img in imgs:
                self.assertRegex(img.attrs.get("width", ""), r"^\d+$")
                self.assertRegex(img.attrs.get("height", ""), r"^\d+$")
                alt = img.attrs.get("alt", "")
                self.assertTrue(alt.strip(), "img sin alt")
                self.assertIn(" ".join(alt.split()), valores, "el alt debe venir del catalogo %s" % i)
            altas = [x for x in imgs if x.attrs.get("fetchpriority") == "high"]
            self.assertEqual(len(altas), 1, "solo la primera captura lleva fetchpriority=high")
            for x in imgs:
                if x not in altas:
                    self.assertEqual(x.attrs.get("loading"), "lazy")

    # ---- 17. CSP ----------------------------------------------------------
    def test_c17_csp_con_hashes_correctos(self):
        def b64(texto):
            import base64
            return "'sha256-%s'" % base64.b64encode(hashlib.sha256(texto.encode("utf-8")).digest()).decode()

        for rel in self.todas_html():
            d = self.doc(rel)
            metas = [n for n in d.todos("meta") if n.attrs.get("http-equiv", "").lower() == "content-security-policy"]
            self.assertEqual(len(metas), 1, "%s: falta CSP en <meta>" % rel)
            pol = {}
            for parte in metas[0].attrs["content"].split(";"):
                trozos = parte.split()
                if trozos:
                    pol[trozos[0]] = trozos[1:]
            self.assertEqual(pol.get("default-src"), ["'self'"], rel)
            self.assertEqual(pol.get("img-src"), ["'self'"], rel)
            self.assertEqual(pol.get("base-uri"), ["'none'"], rel)
            self.assertEqual(pol.get("form-action"), ["'none'"], rel)
            self.assertNotIn("'unsafe-inline'", metas[0].attrs["content"])
            self.assertNotIn("'unsafe-eval'", metas[0].attrs["content"])
            estilos = [b64(s.texto_crudo()) for s in d.estilos()]
            self.assertTrue(estilos, "%s: sin <style>" % rel)
            self.assertEqual(sorted(pol.get("style-src", [])), sorted(estilos), "%s: hashes de style-src" % rel)
            ejecutables = [b64(s.texto_crudo()) for s in d.scripts()
                           if s.attrs.get("type") != "application/ld+json" and "src" not in s.attrs]
            self.assertEqual(sorted(h for h in pol.get("script-src", []) if h.startswith("'sha256-")),
                             sorted(ejecutables), "%s: hashes de script-src" % rel)
            if rel == "index.html":
                self.assertEqual(len(ejecutables), 1)
            for n in d.raiz.recorrer():
                self.assertNotIn("style", n.attrs, "%s: atributo style= viola la CSP" % rel)

    # ---- 18. HTML bien formado --------------------------------------------
    def test_c18_html_bien_formado(self):
        for rel in self.todas_html():
            d = self.doc(rel)
            self.assertEqual(d.errores, [], rel)
            self.assertIsNotNone(d.doctype, "%s: sin doctype" % rel)
            self.assertEqual(d.doctype.strip().lower(), "doctype html", rel)
            ids = d.ids()
            self.assertEqual(len(ids), len(set(ids)), "%s: ids repetidos %s" % (
                rel, sorted({x for x in ids if ids.count(x) > 1})))
            head = d.uno("head")
            primero = [h for h in head.hijos if h.tag != "#text"][0]
            self.assertEqual(primero.tag, "meta")
            self.assertTrue(primero.attrs.get("charset", "").lower() == "utf-8", "%s: charset primero" % rel)
            self.assertIn("width=device-width", d.meta1(name="viewport") or "", rel)
        for i, d in self.paginas_idioma().items():
            self.assertEqual(len(d.todos("h1")), 1, "/%s/ debe tener un unico h1" % i)
            niveles = [int(n.tag[1]) for n in d.raiz.recorrer() if re.fullmatch(r"h[1-6]", n.tag)]
            self.assertEqual(niveles[0], 1)
            for a, b in zip(niveles, niveles[1:]):
                self.assertLessEqual(b, a + 1, "salto de encabezados en /%s/: %s" % (i, niveles))

    # ---- 19. accesibilidad ------------------------------------------------
    def test_c19_landmarks_y_enlace_saltar(self):
        for i, d in self.paginas_idioma().items():
            body = d.uno("body")
            for tag in ("header", "nav", "footer"):
                self.assertTrue(d.todos(tag), "/%s/ sin <%s>" % (i, tag))
            mains = d.todos("main")
            self.assertEqual(len(mains), 1)
            self.assertTrue(mains[0].attrs.get("id"), "<main> necesita id para el enlace de salto")
            primero = next(n for n in body.recorrer() if n.tag == "a")
            self.assertEqual(primero.attrs.get("href"), "#" + mains[0].attrs["id"],
                             "el primer enlace del body debe saltar al <main>")
            self.assertTrue(primero.texto_visible())

    def test_c19_css_foco_movimiento_y_esquema(self):
        for i, d in self.paginas_idioma().items():
            css = self.css_de(d)
            self.assertIn(":focus-visible", css)
            self.assertRegex(css, r"@media\s*\(\s*prefers-reduced-motion\s*:\s*reduce\s*\)")
            self.assertRegex(css, r"@media\s*\(\s*prefers-color-scheme\s*:\s*dark\s*\)")

    # ---- 20. contraste ----------------------------------------------------
    def test_c20_contraste_claro_y_oscuro(self):
        for i, d in self.paginas_idioma().items():
            claro, oscuro = variables_css(self.css_de(d))
            for v in ("--fg", "--bg", "--link", "--muted"):
                self.assertIn(v, claro, "falta %s en :root (colores en hex)" % v)
            self.assertIn("--bg", oscuro)
            self.assertIn("--fg", oscuro)
            for nombre, paleta in (("claro", claro), ("oscuro", {**claro, **oscuro})):
                for v in ("--fg", "--link", "--muted"):
                    for c in (paleta[v], paleta["--bg"]):
                        self.assertRegex(c, r"^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$", "%s %s" % (nombre, v))
                    r = contraste(paleta[v], paleta["--bg"])
                    self.assertGreaterEqual(r, 4.5, "/%s/ %s %s/--bg = %.2f" % (i, nombre, v, r))

    # ---- 22. selector de idioma -------------------------------------------
    def test_c22_selector_de_idioma(self):
        for i, d in self.paginas_idioma().items():
            sel = next((n for n in d.raiz.recorrer() if "data-selector-idioma" in n.attrs), None)
            self.assertIsNotNone(sel, "/%s/ sin elemento con data-selector-idioma" % i)
            enlaces = {a.attrs.get("hreflang"): a for a in sel.buscar("a")}
            self.assertEqual(set(enlaces), set(IDIOMAS))
            for otro, a in enlaces.items():
                self.assertEqual(a.attrs.get("lang"), otro)
                self.assertIn(a.attrs.get("href"), ("/%s/" % otro, self.url(otro)))
                self.assertTrue(a.texto_visible())

    # ---- funciones sin publicar -------------------------------------------
    def test_funciones_sin_publicar_con_insignia(self):
        datos = json.loads((SITE / "data" / "funciones.json").read_text(encoding="utf-8"))
        funciones = datos["funciones"] if isinstance(datos, dict) else datos
        self.assertGreaterEqual(len(funciones), 8)
        self.assertTrue(all(f["estado"] in ("publicado", "sin_publicar") for f in funciones))
        sin = [f for f in funciones if f["estado"] == "sin_publicar"]
        for i, d in self.paginas_idioma().items():
            for f in funciones:
                tarjetas = d.todos(data_funcion=f["id"])
                self.assertEqual(len(tarjetas), 1, "/%s/ tarjeta %s" % (i, f["id"]))
                t = tarjetas[0]
                self.assertEqual(t.attrs.get("data-estado"), f["estado"])
                insignias = [n for n in t.recorrer() if "insignia" in n.clases()]
                if f["estado"] == "sin_publicar":
                    self.assertTrue(insignias and insignias[0].texto_visible(),
                                    "/%s/ %s sin insignia" % (i, f["id"]))
                else:
                    self.assertFalse(insignias, "/%s/ %s publicada con insignia" % (i, f["id"]))
            if sin:
                self.assertIn("uv tool install git+https://github.com/dixi-project/dixi-tower",
                              " ".join(d.nodos_texto()))

    # ---- contenido minimo del plan ----------------------------------------
    def test_contenido_instalacion_y_version(self):
        ver = version_paquete()
        for i, d in self.paginas_idioma().items():
            texto = " ".join(d.nodos_texto())
            self.assertIn("uv tool install dixi-tower", texto)
            self.assertIn("pipx install dixi-tower", texto)
            self.assertIn(ver, texto, "la version actual debe verse en /%s/" % i)
            self.assertIn("MIT", texto)
            self.assertIn("127.0.0.1", texto)


if __name__ == "__main__":
    unittest.main()
