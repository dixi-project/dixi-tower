"""Pruebas de los cinco idiomas del sitio (es, en, pt-BR, fr, de) y del selector.

    python3 -m unittest discover -s tests/sitio

CONTRATO que fija este archivo:
  - `site/sitio.json`: idiomas == [es, en, pt, fr, de]; og_locale pt_BR, fr_FR, de_DE;
    comparativa en /pt/comparativo/, /fr/comparatif/, /de/vergleich/.
  - Catalogos `site/locales/{i}.json` y `comparativa.{i}.json` con las mismas claves
    que es y sin cadenas vacias.
  - 10 paginas (inicio y comparativa por idioma); hreflang absolutos y reciprocos
    (5 + x-default) en cada pagina y en el sitemap (x-default: inicio -> raiz,
    comparativa -> pagina en ingles).
  - Selector: `<details data-selector-idioma>` con 5 `<a lang hreflang href>` hacia
    la ruta equivalente de la MISMA pagina; `aria-current="page"` solo en el activo.
  - `raiz.js`: pt-BR -> /pt/, fr-CA -> /fr/, de-AT -> /de/, idioma desconocido -> /en/.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import types
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_sitio import (BUILD, SITE, Doc, aplanar, construir,  # noqa: E402
                        NOMBRES_PROPIOS, permitido_identico)
import test_comparativa as _tc  # noqa: E402  (solo funciones de apoyo, no la clase de tests)

IDS = ["es", "en", "pt", "fr", "de"]
OG = {"es": "es_ES", "en": "en_US", "pt": "pt_BR", "fr": "fr_FR", "de": "de_DE"}
COMP = {"pt": "/pt/comparativo/", "fr": "/fr/comparatif/", "de": "/de/vergleich/",
        "es": "/es/comparativa/", "en": "/en/comparison/"}
MAX_BYTES = 60 * 1024
# La comparativa crece con cada criterio (tabla y lista por producto): su tope es mayor.
MAX_BYTES_COMPARATIVA = 80 * 1024


def cargar(ruta):
    return json.loads(Path(ruta).read_text(encoding="utf-8"))


def claves(valor, prefijo=""):
    res = set()
    if isinstance(valor, dict):
        for k, v in valor.items():
            res.add(prefijo + k)
            res |= claves(v, prefijo + k + "/")
    elif isinstance(valor, list):
        res.add(prefijo + "[%d]" % len(valor))
        for n, v in enumerate(valor):
            res |= claves(v, prefijo + "[%d]/" % n)
    return res


def cadenas(valor):
    if isinstance(valor, str):
        return [valor]
    if isinstance(valor, dict):
        return [s for v in valor.values() for s in cadenas(v)]
    if isinstance(valor, list):
        return [s for v in valor for s in cadenas(v)]
    return []


def plano(texto):
    return " ".join(texto.replace("`", "").split())


class CatalogosTest(unittest.TestCase):
    """No necesita construir: lee sitio.json y los catalogos."""

    def test_sitio_json_cinco_idiomas(self):
        s = cargar(SITE / "sitio.json")
        self.assertEqual(list(s["idiomas"]), IDS)
        self.assertEqual(s["og_locale"], OG)
        comp = next(p for p in s["paginas"] if p["id"] == "comparativa")
        for i in IDS:
            self.assertEqual(comp["ruta"].get(i), COMP[i], i)
            self.assertIn(i, comp["salida"])
        inicio = next(p for p in s["paginas"] if p["id"] == "inicio")
        for i in IDS:
            self.assertEqual(inicio["ruta"].get(i), "/%s/" % i)
        for i in IDS:
            self.assertIn(i, s["captura"], "captura.%s" % i)
            self.assertIn(i, s["docs"], "docs.%s" % i)

    def _paridad(self, patron):
        base = cargar(SITE / "locales" / (patron % "es"))
        ref = claves(base)
        for i in IDS:
            ruta = SITE / "locales" / (patron % i)
            self.assertTrue(ruta.is_file(), "falta %s" % ruta.name)
            t = cargar(ruta)
            self.assertEqual(sorted(claves(t) ^ ref), [], "%s: claves distintas de es" % ruta.name)
            vacias = [s for s in cadenas(t) if not s.strip()]
            self.assertEqual(vacias, [], "%s: cadenas vacias" % ruta.name)

    def test_paridad_catalogo_general(self):
        self._paridad("%s.json")

    def test_paridad_catalogo_comparativa(self):
        self._paridad("comparativa.%s.json")
        for i in IDS:
            t = cargar(SITE / "locales" / ("comparativa.%s.json" % i))
            self.assertEqual(len(t["meses"]), 12, i)
            for m in ("{d}", "{mes}", "{y}"):
                self.assertIn(m, t["formato_fecha"], i)


class IdiomasSitioTest(unittest.TestCase):
    error = None

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="idiomas-test-"))
        cls.docs = {}
        if not BUILD.is_file():
            cls.error = "site/build.py no existe"
            return
        cls.sitio = cargar(SITE / "sitio.json")
        cls.base = cls.sitio["base_url"]
        cls.dist = cls.tmp / "dist"
        r = construir(cls.dist)
        if r.returncode != 0:
            cls.error = "build.py fallo (%s): %s" % (r.returncode, (r.stderr or r.stdout)[-800:])
            return
        cls.paginas = {p["id"]: p for p in cls.sitio["paginas"]}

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

    def salida(self, pid, i):
        self.assertIn(i, self.paginas[pid]["salida"], "sitio.json: %s sin salida %s" % (pid, i))
        return self.paginas[pid]["salida"][i]

    def pag(self, pid, i):
        return self.doc(self.salida(pid, i))

    def ruta(self, pid, i):
        return self.paginas[pid]["ruta"][i]

    def url(self, pid, i):
        return self.base + self.ruta(pid, i)

    def x_default(self, pid):
        return self.base + "/" if pid == "inicio" else self.url(pid, "en")

    def esperado_alternates(self, pid):
        e = {i: self.url(pid, i) for i in IDS}
        e["x-default"] = self.x_default(pid)
        return e

    def todas(self):
        return [(pid, i) for pid in ("inicio", "comparativa") for i in IDS]

    # ---- 10 paginas ---------------------------------------------------------
    def test_diez_paginas(self):
        self.assertEqual(len(self.todas()), 10)
        for pid, i in self.todas():
            self.assertTrue((self.dist / self.salida(pid, i)).is_file(), "%s/%s" % (pid, i))
        self.assertEqual(self.ruta("comparativa", "pt"), "/pt/comparativo/")
        self.assertEqual(self.ruta("comparativa", "fr"), "/fr/comparatif/")
        self.assertEqual(self.ruta("comparativa", "de"), "/de/vergleich/")
        self.assertTrue((self.dist / "pt/comparativo/index.html").is_file())
        self.assertTrue((self.dist / "fr/comparatif/index.html").is_file())
        self.assertTrue((self.dist / "de/vergleich/index.html").is_file())

    def test_html_lang(self):
        for pid, i in self.todas():
            self.assertEqual(self.pag(pid, i).uno("html").attrs.get("lang"), i, "%s/%s" % (pid, i))

    # ---- hreflang -----------------------------------------------------------
    def test_hreflang_absolutos_y_reciprocos(self):
        for pid, i in self.todas():
            d = self.pag(pid, i)
            self.assertEqual(d.alternates(), self.esperado_alternates(pid), "%s/%s" % (pid, i))
            self.assertEqual(d.canonical(), self.url(pid, i))
            for otro in IDS:
                self.assertEqual(d.alternates()[otro], self.pag(pid, otro).canonical(),
                                 "%s/%s -> %s no recíproco" % (pid, i, otro))
                self.assertTrue(d.alternates()[otro].startswith("https://"))

    def test_hreflang_raiz(self):
        e = {i: self.url("inicio", i) for i in IDS}
        e["x-default"] = self.base + "/"
        self.assertEqual(self.doc("index.html").alternates(), e)

    def test_sitemap_cinco_mas_xdefault(self):
        ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9", "x": "http://www.w3.org/1999/xhtml"}
        arbol = ET.parse(self.dist / "sitemap.xml").getroot()
        por_loc = {u.find("s:loc", ns).text: u for u in arbol.findall("s:url", ns)}
        for pid, i in self.todas():
            loc = self.url(pid, i)
            self.assertIn(loc, por_loc, "sitemap sin %s" % loc)
            links = {l.get("hreflang"): l.get("href") for l in por_loc[loc].findall("x:link", ns)
                     if l.get("rel") == "alternate"}
            self.assertEqual(links, self.esperado_alternates(pid), loc)

    # ---- Open Graph ---------------------------------------------------------
    def test_og_locale_y_alternates(self):
        for pid, i in self.todas():
            d = self.pag(pid, i)
            self.assertEqual(d.meta1(property="og:locale"), OG[i], "%s/%s" % (pid, i))
            alt = d.metas(property="og:locale:alternate")
            self.assertEqual(len(alt), 4, "%s/%s: 4 alternates" % (pid, i))
            self.assertEqual(set(alt), {OG[x] for x in IDS if x != i})

    # ---- selector -----------------------------------------------------------
    def test_selector_details_con_cinco_enlaces(self):
        for pid, i in self.todas():
            d = self.pag(pid, i)
            sels = [n for n in d.raiz.recorrer() if "data-selector-idioma" in n.attrs]
            self.assertEqual(len(sels), 1, "%s/%s: un unico selector" % (pid, i))
            sel = sels[0]
            self.assertEqual(sel.tag, "details", "%s/%s: el selector es <details>" % (pid, i))
            self.assertFalse(d.todos("select"), "sin <select>")
            enlaces = sel.buscar("a")
            por_idioma = {}
            for a in enlaces:
                por_idioma[a.attrs.get("hreflang")] = a
            self.assertEqual(set(por_idioma), set(IDS))
            self.assertEqual(len(list(sel.buscar("a"))), 5)
            for otro, a in por_idioma.items():
                self.assertEqual(a.attrs.get("lang"), otro)
                self.assertIn(a.attrs.get("href"), (self.ruta(pid, otro), self.url(pid, otro)),
                              "%s/%s: el selector debe llevar a la MISMA pagina en %s" % (pid, i, otro))
                self.assertTrue(a.texto_visible(), "%s/%s: enlace %s sin endonimo" % (pid, i, otro))
            actuales = [o for o, a in por_idioma.items() if "aria-current" in a.attrs]
            self.assertEqual(actuales, [i], "%s/%s: aria-current solo en el activo" % (pid, i))
            self.assertEqual(por_idioma[i].attrs["aria-current"], "page")
            self.assertTrue(next(sel.buscar("summary"), None) is not None, "falta <summary>")

    def test_selector_endonimos_distintos(self):
        for pid, i in self.todas():
            sel = next(n for n in self.pag(pid, i).raiz.recorrer() if "data-selector-idioma" in n.attrs)
            nombres = [a.texto_visible() for a in sel.buscar("a")]
            self.assertEqual(len(set(nombres)), 5, nombres)

    # ---- titulos y descripciones --------------------------------------------
    def test_titulos_y_descripciones_unicos(self):
        for pid in ("inicio", "comparativa"):
            titulos = [self.pag(pid, i).titulo() for i in IDS]
            descs = [self.pag(pid, i).meta1(name="description") for i in IDS]
            self.assertTrue(all(titulos) and all(descs), pid)
            self.assertEqual(len(set(titulos)), 5, "%s: titulos repetidos %s" % (pid, titulos))
            self.assertEqual(len(set(descs)), 5, "%s: descripciones repetidas" % pid)
            for t in titulos:
                self.assertLessEqual(len(t), 65, t)
            for dsc in descs:
                self.assertTrue(70 <= len(dsc) <= 165, "%d: %s" % (len(dsc), dsc))
        todos = [self.pag(p, i).titulo() for p, i in self.todas()]
        self.assertEqual(len(set(todos)), 10)

    # ---- sin mezcla de idiomas ---------------------------------------------
    @staticmethod
    def _identico_ok(texto, extra):
        """Como ComparativaTest._identico_ok: admite nombres propios y datos de comparativa.json."""
        return _tc.ComparativaTest._identico_ok(None, texto, extra)

    def test_sin_mezcla_por_cada_par(self):
        extra = _tc.ComparativaTest._propios(types.SimpleNamespace(datos=lambda: _tc.cargar(_tc.DATOS)))
        for pid in ("inicio", "comparativa"):
            nodos = {i: set(self.pag(pid, i).nodos_texto()) for i in IDS}
            completo = {i: " ".join(self.pag(pid, i).nodos_texto()) for i in IDS}
            for a in IDS:
                for b in IDS:
                    if a >= b:
                        continue
                    for t in sorted(nodos[a] & nodos[b]):
                        self.assertTrue(self._identico_ok(t, extra),
                                        "%s: texto identico en %s y %s: %r" % (pid, a, b, t))
            cats = {i: aplanar(cargar(SITE / "locales" / ("%s.json" % i))) for i in IDS}
            for i in IDS:
                for otro in IDS:
                    if otro == i:
                        continue
                    for k, v in cats[i].items():
                        if not isinstance(v, str):
                            continue
                        p = plano(v)
                        if len(p.split()) < 3 or self._identico_ok(p, extra):
                            continue
                        self.assertNotIn(p, completo[otro],
                                         "%s: texto de %s (%s) aparece en %s" % (pid, i, k, otro))
        for a in IDS:
            for b in IDS:
                if a < b:
                    ca, cb = cargar(SITE / "locales" / ("%s.json" % a)), cargar(SITE / "locales" / ("%s.json" % b))
                    fa, fb = aplanar(ca), aplanar(cb)
                    for k, v in fa.items():
                        if isinstance(v, str) and len(plano(v).split()) >= 3 and not self._identico_ok(plano(v), extra):
                            self.assertNotEqual(v, fb.get(k), "clave %s identica en %s y %s" % (k, a, b))

    def test_comparativa_catalogos_no_identicos_entre_pares(self):
        t = {i: cargar(SITE / "locales" / ("comparativa.%s.json" % i)) for i in IDS}
        for a in IDS:
            for b in IDS:
                if a >= b:
                    continue
                for x, y in zip(cadenas(t[a]), cadenas(t[b])):
                    if x == y and len(plano(x).split()) >= 3:
                        self.assertTrue(permitido_identico(plano(x)),
                                        "comparativa: texto igual en %s y %s: %r" % (a, b, x))

    # ---- peso ---------------------------------------------------------------
    def test_peso_maximo_60kb(self):
        for pid, i in self.todas():
            tam = (self.dist / self.salida(pid, i)).stat().st_size
            tope = MAX_BYTES_COMPARATIVA if pid == "comparativa" else MAX_BYTES
            self.assertLessEqual(tam, tope, "%s/%s pesa %d bytes" % (pid, i, tam))

    # ---- raiz.js ------------------------------------------------------------
    def test_raiz_detecta_los_cinco_idiomas(self):
        node = shutil.which("node")
        if not node:
            self.fail("node no disponible: no se puede ejecutar el script de la raiz")
        d = self.doc("index.html")
        js = [s for s in d.scripts() if s.attrs.get("type", "") != "application/ld+json"][0].texto_crudo()
        casos = [
            (["pt-BR"], "/pt/"), (["pt-PT"], "/pt/"), (["fr-CA"], "/fr/"), (["de-AT"], "/de/"),
            (["it"], "/en/"), (["it", "de-DE"], "/de/"), (["es-MX", "fr"], "/es/"),
            (["DE"], "/de/"), ([], "/en/"),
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

    def test_raiz_enlaces_a_los_cinco(self):
        d = self.doc("index.html")
        enlaces = {a.attrs["hreflang"]: a for a in d.todos("a") if a.attrs.get("hreflang")}
        self.assertEqual(set(enlaces), set(IDS))


if __name__ == "__main__":
    unittest.main()
