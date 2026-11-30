"""Pruebas de la pagina de comparativa del sitio publico (PR2, criterios 21, 23, 26, 27, 29).

    python3 -m unittest discover -s tests/sitio

Archivo NUEVO: no modifica `test_sitio.py` (criterio 28). Reutiliza sus helpers
(Doc, construir, ...) y construye el sitio con `python3 site/build.py --out <tmp>`.
Si la comparativa no existe, cada prueba falla con un mensaje claro (sin skip).

CONTRATO que fija este archivo
------------------------------
Datos neutrales: `site/data/comparativa.json`
  {"verificado": "YYYY-MM-DD", "criterios": [id, ...],
   "productos": [{"id", "nombre", "web": https, "repo"?: https,
                  "valores": {<criterio>: {"v": si|no|parcial|desconocido|texto,
                                           "literal"?: str, "estado"?: "en_desarrollo",
                                           "fuentes": [<id de fuentes>]}}}],
   "fuentes": {<id>: {"url": https, "consultado": "YYYY-MM-DD"}}}
  - Todo producto trae TODOS los criterios en `valores`.
  - `texto` exige `literal` o una nota `notas["<producto>.<criterio>"]`.
  - Toda celda distinta de `desconocido` lleva >=1 fuente que existe en `fuentes`.
Texto traducible: `site/locales/comparativa.es.json` y `comparativa.en.json`
  (mismas claves; sin vacios): `criterios.<id>.{nombre,ayuda}`,
  `notas["<producto>.<criterio>"]`, `productos.<id>.resumen`, `metodologia`,
  `aviso`, `correcciones`, `fortalezas`, `limitaciones`, `para_quien`
  (cada uno: cadena, lista o dict de cadenas).
Paginas (registradas en `site/sitio.json` como id `comparativa`):
  /es/comparativa/ -> es/comparativa/index.html
  /en/comparison/  -> en/comparison/index.html
  x-default de la comparativa = la pagina en ingles.
Marcado: region `div[role=region][aria-labelledby][tabindex=0]` con una unica
  `<table>` con `<caption>`; `th[scope=col][data-criterio]` por criterio;
  `tr[data-producto]` con `th[scope=row]`; `td[data-valor]` (sin
  `data-criterio`: el criterio de cada celda es el de su columna, en el orden de
  los `th[scope=col][data-criterio]`, para no repetirlo en cada celda) con
  icono `[aria-hidden=true]` + texto visible (es: Si/Parcial/No/Sin dato;
  en: Yes/Partial/No/No data); `td[data-estado=en_desarrollo]` con insignia
  visible ("en desarrollo" / "in development"); nota enlazada con
  `a[href="#nota-<producto>-<criterio>"]` y ancla `id="nota-<producto>-<criterio>"`;
  `<time datetime=verificado>` con fecha (es "28 de noviembre de 2026",
  en "November 28, 2026"); `#fuentes` con un `<a href=url>` y un
  `<time datetime=consultado>` por fuente; enlace de correccion a
  https://github.com/dixi-project/dixi-tower/issues/new?template=correccion-comparativa.yml
Selector de idioma de la comparativa: es -> /es/comparativa/, en -> /en/comparison/.
"""
import json
import re
import shutil
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_sitio import (BUILD, IDIOMAS, NOMBRES_PROPIOS, REPO, SITE, SITIO_JSON,  # noqa: E402
                        Doc, cargar_catalogo, construir, permitido_identico)

_COMP = next(p for p in SITIO_JSON["paginas"] if p["id"] == "comparativa")
PAGINAS = {i: _COMP["salida"][i] for i in IDIOMAS}
RUTAS = {i: _COMP["ruta"][i] for i in IDIOMAS}
VALORES = ("si", "no", "parcial", "desconocido", "texto")
TEXTO_VALOR = {i: {k: cargar_catalogo(i)["comparativa.valor." + k]
                   for k in ("si", "parcial", "no", "desconocido")} for i in IDIOMAS}
EN_DESARROLLO = {i: cargar_catalogo(i)["comparativa.en_desarrollo"] for i in IDIOMAS}
_CT = {i: json.loads((SITE / "locales" / ("comparativa.%s.json" % i)).read_text(encoding="utf-8"))
       for i in IDIOMAS}
MESES = {i: _CT[i]["meses"] for i in IDIOMAS}
ISO = re.compile(r"^\d{4}-\d{2}-\d{2}$")
PRODUCTOS_MINIMOS = ["Dixi Tower", "Orca", "Conductor", "Paradev", "Claude Squad", "dmux",
                     "Nimbalyst", "Vibe Kanban", "Parallel Code", "Claude Code", "Codex",
                     "Cursor", "Copilot"]
SUPERIORIDAD = re.compile(
    r"\b(el [uú]nico|la [uú]nica|the only|mejor que|better than|el mejor|la mejor|the best)\b",
    re.I)
URL_ISSUE = "https://github.com/dixi-project/dixi-tower/issues/new?template=correccion-comparativa.yml"
PLANTILLA_ISSUE = REPO / ".github" / "ISSUE_TEMPLATE" / "correccion-comparativa.yml"
DATOS = SITE / "data" / "comparativa.json"


def iso_valida(texto):
    if not isinstance(texto, str) or not ISO.match(texto):
        return False
    try:
        date.fromisoformat(texto)
    except ValueError:
        return False
    return True


def fecha_legible(idioma, iso):
    y, m, d = (int(x) for x in iso.split("-"))
    return (_CT[idioma]["formato_fecha"].replace("{d}", str(d))
            .replace("{mes}", MESES[idioma][m - 1]).replace("{y}", str(y)))


def cadenas(valor):
    """Todas las cadenas de un valor JSON anidado."""
    if isinstance(valor, str):
        return [valor]
    if isinstance(valor, dict):
        return [s for v in valor.values() for s in cadenas(v)]
    if isinstance(valor, list):
        return [s for v in valor for s in cadenas(v)]
    return []


def claves(valor, prefijo=""):
    """Rutas de claves (las listas aportan su longitud)."""
    res = set()
    if isinstance(valor, dict):
        for k, v in valor.items():
            res.add(prefijo + k)
            res |= claves(v, prefijo + k + "/")
    elif isinstance(valor, list):
        res.add(prefijo + "[%d]" % len(valor))
    return res


def plano(texto):
    return " ".join(texto.replace("`", "").split())


def visible(nodo):
    """Texto visible de un nodo, sin subarboles aria-hidden."""
    partes = []

    def rec(n):
        if n.tag == "#text":
            partes.append(n.texto)
        elif n.tag in ("script", "style", "noscript") or n.attrs.get("aria-hidden") == "true":
            return
        else:
            for h in n.hijos:
                rec(h)
    rec(nodo)
    return " ".join(" ".join(partes).split())


def cargar(ruta):
    return json.loads(Path(ruta).read_text(encoding="utf-8"))


class ComparativaTest(unittest.TestCase):
    error = None
    docs = {}

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="comparativa-test-"))
        cls.docs = {}
        if not BUILD.is_file():
            cls.error = "site/build.py no existe"
            return
        cls.sitio_json = cargar(SITE / "sitio.json")
        cls.base = cls.sitio_json["base_url"]
        cls.dist = cls.tmp / "dist"
        r = construir(cls.dist)
        if r.returncode != 0:
            cls.error = "build.py fallo (%s): %s" % (r.returncode, (r.stderr or r.stdout)[-800:])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def setUp(self):
        if self.error:
            self.fail(self.error)

    # helpers -----------------------------------------------------------------
    def doc(self, rel):
        if rel not in self.docs:
            ruta = self.dist / rel
            self.assertTrue(ruta.is_file(), "falta %s en la salida (la comparativa no existe)" % rel)
            self.docs[rel] = Doc(ruta.read_text(encoding="utf-8"))
        return self.docs[rel]

    def pag(self, idioma):
        return self.doc(PAGINAS[idioma])

    def url(self, idioma):
        return self.base + RUTAS[idioma]

    def datos(self):
        self.assertTrue(DATOS.is_file(), "falta site/data/comparativa.json")
        return cargar(DATOS)

    def textos(self, idioma):
        ruta = SITE / "locales" / ("comparativa.%s.json" % idioma)
        self.assertTrue(ruta.is_file(), "falta site/locales/comparativa.%s.json" % idioma)
        return cargar(ruta)

    def celdas_de_fila(self, doc, fila):
        """{criterio: td} por posicion: el criterio de una celda es el de su columna."""
        tabla = doc.todos("table")[0]
        orden = [n.attrs.get("data-criterio") for n in tabla.buscar("th")
                 if n.attrs.get("scope") == "col" and n.attrs.get("data-criterio")]
        tds = list(fila.buscar("td"))
        self.assertEqual(len(tds), len(orden), "una celda por criterio en %s" % fila.attrs.get("data-producto"))
        for td in tds:
            self.assertNotIn("data-criterio", td.attrs,
                             "las celdas no repiten data-criterio: lo da su columna (peso de la pagina)")
        return dict(zip(orden, tds))

    def celdas(self, datos):
        for p in datos["productos"]:
            for c in datos["criterios"]:
                yield p, c, p["valores"][c]

    # ---- existencia -----------------------------------------------------------
    def test_paginas_existen_con_idioma(self):
        for i in IDIOMAS:
            d = self.pag(i)
            self.assertEqual(d.uno("html").attrs.get("lang"), i)
            self.assertEqual(len(d.todos("main")), 1)

    # ---- criterio 23: esquema de datos -----------------------------------------
    def test_c23_esquema_datos(self):
        d = self.datos()
        self.assertTrue(iso_valida(d.get("verificado")), "verificado debe ser ISO valido")
        self.assertLessEqual(date.fromisoformat(d["verificado"]), date.today())
        crit = d["criterios"]
        self.assertTrue(crit and all(isinstance(c, str) and c for c in crit))
        self.assertEqual(len(crit), len(set(crit)))
        fuentes = d["fuentes"]
        self.assertTrue(fuentes)
        for fid, f in fuentes.items():
            self.assertTrue(f["url"].startswith("https://"), "fuente %s no es https" % fid)
            self.assertTrue(iso_valida(f.get("consultado")), "fuente %s sin consultado ISO" % fid)
            self.assertLessEqual(date.fromisoformat(f["consultado"]), date.today())
        ids = [p["id"] for p in d["productos"]]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertIn("dixi-tower", ids)
        notas = self.textos("es").get("notas", {})
        for p in d["productos"]:
            self.assertTrue(p["nombre"].strip())
            self.assertTrue(p["web"].startswith("https://"), p["id"])
            if p.get("repo"):
                self.assertTrue(p["repo"].startswith("https://"), p["id"])
            self.assertEqual(sorted(p["valores"]), sorted(crit),
                             "%s debe traer todos los criterios" % p["id"])
        for p, c, cel in self.celdas(d):
            etiqueta = "%s.%s" % (p["id"], c)
            self.assertIn(cel["v"], VALORES, etiqueta)
            if cel["v"] != "desconocido":
                self.assertTrue(cel.get("fuentes"), "%s sin fuentes" % etiqueta)
                for f in cel["fuentes"]:
                    self.assertIn(f, fuentes, "%s cita fuente inexistente %s" % (etiqueta, f))
            if cel["v"] == "texto":
                self.assertTrue(cel.get("literal") or etiqueta in notas,
                                "%s: texto sin literal ni nota" % etiqueta)
            if "estado" in cel:
                self.assertEqual(cel["estado"], "en_desarrollo", etiqueta)

    def test_c23_productos_minimos(self):
        nombres = " | ".join(p["nombre"].lower() for p in self.datos()["productos"])
        for n in PRODUCTOS_MINIMOS:
            self.assertIn(n.lower(), nombres, "falta el producto %s" % n)

    def test_funciones_en_desarrollo_marcadas(self):
        d = self.datos()
        dt = next(p for p in d["productos"] if p["id"] == "dixi-tower")
        marcadas = [c for c, v in dt["valores"].items() if v.get("estado") == "en_desarrollo"]
        for i in IDIOMAS:
            doc = self.pag(i)
            fila = doc.uno("tr", data_producto="dixi-tower")
            self.assertIsNotNone(fila)
            for c in marcadas:
                td = self.celdas_de_fila(doc, fila).get(c)
                self.assertIsNotNone(td, "%s/%s" % (i, c))
                self.assertEqual(td.attrs.get("data-estado"), "en_desarrollo")
                self.assertRegex(visible(td), "(?i)" + re.escape(EN_DESARROLLO[i]), "%s: insignia visible en %s" % (i, c))
            for p, c, cel in self.celdas(d):
                if cel.get("estado") != "en_desarrollo":
                    td = self.celdas_de_fila(doc, doc.uno("tr", data_producto=p["id"]))[c]
                    self.assertNotEqual(td.attrs.get("data-estado"), "en_desarrollo")

    # ---- catalogos de la comparativa --------------------------------------------
    def test_c23_textos_mismas_claves_sin_vacios(self):
        es, en = self.textos("es"), self.textos("en")
        for i in IDIOMAS:
            self.assertEqual(sorted(claves(self.textos(i))), sorted(claves(en)),
                             "comparativa.%s.json y comparativa.en.json deben tener las mismas claves" % i)
        for nombre, t in ((i, self.textos(i)) for i in IDIOMAS):
            for k in ("criterios", "notas", "productos", "metodologia", "aviso", "correcciones",
                      "fortalezas", "limitaciones", "para_quien"):
                self.assertIn(k, t, "%s: falta %s" % (nombre, k))
                self.assertTrue(cadenas(t[k]), "%s: %s vacio" % (nombre, k))
            todas = cadenas(t)
            self.assertTrue(all(s.strip() for s in todas), "%s: cadena vacia" % nombre)
        d = self.datos()
        for t in (self.textos(i) for i in IDIOMAS):
            for c in d["criterios"]:
                self.assertTrue(t["criterios"][c]["nombre"].strip(), c)
                self.assertTrue(t["criterios"][c]["ayuda"].strip(), c)
            for p in d["productos"]:
                self.assertTrue(t["productos"][p["id"]]["resumen"].strip(), p["id"])
            pares = {(p["id"], c) for p in d["productos"] for c in d["criterios"]}
            for k in t["notas"]:
                self.assertIn("." in k and tuple(k.split(".", 1)), pares, "nota %s sin celda" % k)

    def test_c23_textos_traducidos_no_identicos(self):
        en = self.textos("en")
        extra = self._propios()
        for i in IDIOMAS:
            if i == "en":
                continue
            pares = list(zip(cadenas(self.textos(i)), cadenas(en)))
            self.assertTrue(pares)
            for a, b in pares:
                if a == b:
                    self.assertTrue(self._identico_ok(a, extra), "texto igual en %s y en: %r" % (i, a))

    def _propios(self):
        d = self.datos()
        palabras = set()
        for p in d["productos"]:
            palabras |= set(re.findall(r"[^\W\d_][\w.-]*", (p["nombre"] + " " + p["id"]).lower()))
            for v in p["valores"].values():
                if v.get("literal"):
                    palabras |= set(re.findall(r"[^\W\d_][\w.-]*", v["literal"].lower()))
        return palabras

    def _identico_ok(self, texto, extra):
        t = plano(texto)
        if permitido_identico(t):
            return True
        palabras = re.findall(r"[^\W\d_][\w.-]*", t.lower())
        return all(p in NOMBRES_PROPIOS or p in extra for p in palabras)

    # ---- criterio 21: tabla accesible ---------------------------------------------
    def test_c21_tabla_accesible(self):
        d = self.datos()
        for i in IDIOMAS:
            doc = self.pag(i)
            regiones = [n for n in doc.todos("div") + doc.todos("section")
                        if n.attrs.get("role") == "region" and n.buscar("table")
                        and list(n.buscar("table"))]
            self.assertEqual(len(regiones), 1, "/%s/ una region role=region con la tabla" % i)
            r = regiones[0]
            self.assertEqual(r.attrs.get("tabindex"), "0")
            etiqueta = r.attrs.get("aria-labelledby")
            self.assertTrue(etiqueta and etiqueta in doc.ids(), "aria-labelledby debe apuntar a un id existente")
            self.assertTrue(visible(next(doc.raiz.buscar(id=etiqueta))).strip())
            tablas = doc.todos("table")
            self.assertEqual(len(tablas), 1)
            t = tablas[0]
            caps = [n for n in t.buscar("caption")]
            self.assertEqual(len(caps), 1, "<caption> obligatorio")
            self.assertTrue(visible(caps[0]))
            cols = [n for n in t.buscar("th") if n.attrs.get("scope") == "col"]
            self.assertGreaterEqual(len(cols), len(d["criterios"]))
            self.assertEqual({n.attrs.get("data-criterio") for n in cols if n.attrs.get("data-criterio")},
                             set(d["criterios"]))
            for n in t.buscar("th"):
                self.assertIn(n.attrs.get("scope"), ("col", "row"), "todo <th> lleva scope")
            ids_filas = [n.attrs.get("data-producto") for n in t.buscar("tr") if n.attrs.get("data-producto")]
            self.assertEqual(ids_filas, [p["id"] for p in d["productos"]], "orden de filas = orden de datos")
            textos = self.textos(i)
            for p in d["productos"]:
                fila = doc.uno("tr", data_producto=p["id"])
                filas_th = [n for n in fila.buscar("th") if n.attrs.get("scope") == "row"]
                self.assertEqual(len(filas_th), 1, p["id"])
                self.assertIn(p["nombre"], visible(filas_th[0]))
                tds = self.celdas_de_fila(doc, fila)
                self.assertEqual(set(tds), set(d["criterios"]), p["id"])
                for c, cel in p["valores"].items():
                    td = tds[c]
                    self.assertEqual(td.attrs.get("data-valor"), cel["v"], "%s.%s" % (p["id"], c))
                    vis = visible(td)
                    if cel["v"] == "texto":
                        self.assertTrue(vis, "%s.%s celda de texto vacia" % (p["id"], c))
                        if cel.get("literal"):
                            self.assertIn(cel["literal"], vis)
                    else:
                        esperado = TEXTO_VALOR[i][cel["v"]]
                        self.assertTrue(vis.startswith(esperado),
                                        "/%s/ %s.%s: texto visible %r debe empezar por %r" % (
                                            i, p["id"], c, vis, esperado))
                        iconos = [n for n in td.recorrer() if n.attrs.get("aria-hidden") == "true"]
                        self.assertTrue(iconos, "%s.%s sin icono aria-hidden" % (p["id"], c))
                    clave = "%s.%s" % (p["id"], c)
                    if clave in textos["notas"]:
                        ancla = "nota-%s-%s" % (p["id"], c)
                        enlaces = [a for a in td.buscar("a") if a.attrs.get("href") == "#" + ancla]
                        self.assertTrue(enlaces, "%s: celda sin enlace a la nota" % clave)
                        self.assertTrue(visible(enlaces[0]), "enlace de nota sin texto")
                        self.assertIn(ancla, doc.ids(), "ancla de nota inexistente: %s" % ancla)
                        self.assertIn(plano(textos["notas"][clave]), doc.texto_cuerpo())

    def test_c21_resumen_criterios_y_productos_visibles(self):
        d = self.datos()
        for i in IDIOMAS:
            cuerpo = self.pag(i).texto_cuerpo()
            t = self.textos(i)
            for c in d["criterios"]:
                self.assertIn(plano(t["criterios"][c]["nombre"]), cuerpo)
                self.assertIn(plano(t["criterios"][c]["ayuda"]), cuerpo)
            for p in d["productos"]:
                self.assertIn(plano(t["productos"][p["id"]]["resumen"]), cuerpo)

    # ---- criterio 23: secciones, fecha, fuentes, correccion -----------------------
    def test_c23_secciones_de_texto_visibles(self):
        for i in IDIOMAS:
            cuerpo = self.pag(i).texto_cuerpo()
            t = self.textos(i)
            for k in ("metodologia", "aviso", "correcciones", "fortalezas", "limitaciones", "para_quien"):
                for s in cadenas(t[k]):
                    self.assertIn(plano(s), cuerpo, "/%s/ no muestra %s: %r" % (i, k, s[:50]))

    def test_c23_fecha_de_verificacion_visible(self):
        d = self.datos()
        for i in IDIOMAS:
            doc = self.pag(i)
            tiempos = [n for n in doc.todos("time") if n.attrs.get("datetime") == d["verificado"]]
            self.assertTrue(tiempos, "/%s/ sin <time datetime=%s>" % (i, d["verificado"]))
            self.assertIn(fecha_legible(i, d["verificado"]), doc.texto_cuerpo())

    def test_c23_lista_de_fuentes(self):
        d = self.datos()
        for i in IDIOMAS:
            doc = self.pag(i)
            self.assertIn("fuentes", doc.ids(), "falta #fuentes")
            sec = doc.uno("section", id="fuentes") or next(doc.raiz.buscar(id="fuentes"))
            hrefs = [a.attrs.get("href") for a in sec.buscar("a")]
            fechas = {n.attrs.get("datetime") for n in sec.buscar("time")}
            for fid, f in d["fuentes"].items():
                self.assertIn(f["url"], hrefs, "/%s/ #fuentes sin enlace a %s" % (i, fid))
                self.assertIn(f["consultado"], fechas)
            for a in sec.buscar("a"):
                self.assertTrue(visible(a), "enlace de fuente sin texto")

    def test_c23_enlace_de_correccion(self):
        for i in IDIOMAS:
            hrefs = [a.attrs.get("href", "") for a in self.pag(i).todos("a")]
            self.assertIn(URL_ISSUE, hrefs, "/%s/ sin enlace para proponer correcciones" % i)

    # ---- criterio 29: plantilla de issue ----------------------------------------
    def test_c29_plantilla_de_issue(self):
        self.assertTrue(PLANTILLA_ISSUE.is_file(), "falta %s" % PLANTILLA_ISSUE.relative_to(REPO))
        txt = PLANTILLA_ISSUE.read_text(encoding="utf-8")
        self.assertNotIn("\t", txt, "YAML no admite tabuladores")
        self.assertRegex(txt, r"(?m)^name:\s*\S")
        self.assertRegex(txt, r"(?m)^description:\s*\S")
        self.assertRegex(txt, r"(?m)^body:\s*$")
        items = re.findall(r"(?m)^\s*-\s+type:\s*(\S+)", txt)
        self.assertTrue(items, "body sin elementos")
        self.assertTrue(set(items) <= {"markdown", "textarea", "input", "dropdown", "checkboxes"}, items)
        self.assertIn("textarea", items)
        self.assertRegex(txt, r"(?m)^\s+attributes:\s*$")
        try:
            import yaml  # opcional
        except ImportError:
            return
        datos = yaml.safe_load(txt)
        self.assertTrue(datos["name"] and datos["description"] and isinstance(datos["body"], list))

    # ---- criterio 26: i18n / SEO / calidad ---------------------------------------
    def test_c26_hreflang_canonical_reciprocos(self):
        esperado = {i: self.url(i) for i in IDIOMAS}
        esperado["x-default"] = self.url("en")
        for i in IDIOMAS:
            d = self.pag(i)
            self.assertEqual(d.alternates(), esperado, i)
            self.assertEqual(d.canonical(), self.url(i))
            self.assertEqual(len(d.enlaces("canonical")), 1)
        for i in IDIOMAS:
            for otro in IDIOMAS:
                self.assertEqual(self.pag(i).alternates()[otro], self.pag(otro).canonical())

    def test_c26_titulos_y_descripciones_unicos_en_todo_el_sitio(self):
        titulos, descs = {}, {}
        for p in sorted(self.dist.rglob("*.html")):
            rel = p.relative_to(self.dist).as_posix()
            d = self.doc(rel)
            if d.titulo():
                titulos.setdefault(d.titulo(), []).append(rel)
            if d.meta1(name="description"):
                descs.setdefault(d.meta1(name="description"), []).append(rel)
        for nombre, mapa in (("titulo", titulos), ("description", descs)):
            for v, rels in mapa.items():
                self.assertEqual(len(rels), 1, "%s repetido en %s" % (nombre, rels))
        for i in IDIOMAS:
            d = self.pag(i)
            self.assertTrue(d.titulo())
            self.assertLessEqual(len(d.titulo()), 65, d.titulo())
            desc = d.meta1(name="description") or ""
            self.assertTrue(70 <= len(desc) <= 165, "description %s: %d" % (i, len(desc)))

    def test_c26_open_graph(self):
        og = self.sitio_json["og_locale"]
        for i in IDIOMAS:
            d = self.pag(i)
            self.assertEqual(d.meta1(property="og:locale"), og[i])
            self.assertEqual(set(d.metas(property="og:locale:alternate")),
                             {og[x] for x in IDIOMAS if x != i})
            self.assertEqual(len(d.metas(property="og:locale:alternate")), len(IDIOMAS) - 1)
            self.assertEqual(d.meta1(property="og:title"), d.titulo())
            self.assertEqual(d.meta1(property="og:description"), d.meta1(name="description"))
            self.assertEqual(d.meta1(property="og:url"), self.url(i))
            img = d.meta1(property="og:image")
            self.assertTrue(img and (self.dist / img[len(self.base) + 1:]).is_file())

    def test_c26_json_ld_con_breadcrumb(self):
        for i in IDIOMAS:
            d = self.pag(i)
            bloques = [s for s in d.scripts() if s.attrs.get("type") == "application/ld+json"]
            self.assertTrue(bloques, "sin JSON-LD")
            nodos = []
            for b in bloques:
                ld = json.loads(b.texto_crudo())
                self.assertIn(ld.get("@context"), ("https://schema.org", "https://schema.org/", "http://schema.org"))
                nodos += ld["@graph"] if "@graph" in ld else [ld]
            tipos = {n.get("@type"): n for n in nodos}
            self.assertIn("BreadcrumbList", tipos)
            self.assertTrue(set(tipos) & {"WebPage", "SoftwareApplication", "Article", "CollectionPage"},
                            "falta un nodo de pagina")
            pagina = next(n for t, n in tipos.items() if t != "BreadcrumbList")
            self.assertEqual(pagina.get("inLanguage"), i)
            self.assertEqual(pagina.get("url"), self.url(i))
            self.assertTrue(pagina.get("name"))
            items = tipos["BreadcrumbList"]["itemListElement"]
            self.assertGreaterEqual(len(items), 2)
            self.assertEqual([x["position"] for x in items], list(range(1, len(items) + 1)))
            for x in items:
                self.assertEqual(x["@type"], "ListItem")
                self.assertTrue(x["name"])
            urls = [x["item"] if isinstance(x["item"], str) else x["item"]["@id"] for x in items]
            self.assertEqual(urls[0], "%s/%s/" % (self.base, i))
            self.assertEqual(urls[-1], self.url(i))

    def test_c26_sitemap_con_comparativa(self):
        ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9", "x": "http://www.w3.org/1999/xhtml"}
        arbol = ET.parse(self.dist / "sitemap.xml").getroot()
        por_loc = {u.find("s:loc", ns).text: u for u in arbol.findall("s:url", ns)}
        for i in IDIOMAS:
            self.assertIn(self.url(i), por_loc, "sitemap sin %s" % self.url(i))
            links = {l.get("hreflang"): l.get("href") for l in por_loc[self.url(i)].findall("x:link", ns)
                     if l.get("rel") == "alternate"}
            esperado = {x: self.url(x) for x in IDIOMAS}
            esperado["x-default"] = self.url("en")
            self.assertEqual(links, esperado)
            self.assertIsNone(por_loc[self.url(i)].find("s:lastmod", ns))

    def test_c26_enlace_desde_inicio_y_selector_equivalente(self):
        for i in IDIOMAS:
            inicio = self.doc("%s/index.html" % i)
            hrefs = [a.attrs.get("href") for a in inicio.todos("a")]
            self.assertTrue(RUTAS[i] in hrefs or self.url(i) in hrefs,
                            "/%s/ debe enlazar la comparativa" % i)
            sel = next(n for n in self.pag(i).raiz.recorrer() if "data-selector-idioma" in n.attrs)
            enlaces = {a.attrs.get("hreflang"): a.attrs.get("href") for a in sel.buscar("a")}
            self.assertEqual(set(enlaces), set(IDIOMAS))
            for otro in IDIOMAS:
                self.assertIn(enlaces[otro], (RUTAS[otro], self.url(otro)),
                              "el selector de la comparativa debe llevar a su equivalente")
            casa = [a.attrs.get("href") for a in self.pag(i).todos("a")]
            self.assertTrue("/%s/" % i in casa or "%s/%s/" % (self.base, i) in casa,
                            "la comparativa debe enlazar su inicio")

    def test_c26_sin_mezcla_de_idiomas(self):
        extra = self._propios()
        nodos = {i: set(self.pag(i).nodos_texto()) for i in IDIOMAS}
        for a in IDIOMAS:
            for b in IDIOMAS:
                if a < b:
                    for t in sorted(nodos[a] & nodos[b]):
                        self.assertTrue(self._identico_ok(t, extra), "texto identico en %s y %s: %r" % (a, b, t))
        for i in IDIOMAS:
            for otro in IDIOMAS:
                if otro == i:
                    continue
                completo = " ".join(self.pag(otro).nodos_texto())
                for s in cadenas(self.textos(i)):
                    p = plano(s)
                    if len(p.split()) < 3 or self._identico_ok(p, extra):
                        continue
                    self.assertNotIn(p, completo, "texto de %s aparece en la pagina %s" % (i, otro))

    def test_c26_calidad_html_y_pesos(self):
        for i in IDIOMAS:
            d = self.pag(i)
            self.assertEqual(d.errores, [])
            self.assertEqual((d.doctype or "").strip().lower(), "doctype html")
            ids = d.ids()
            self.assertEqual(len(ids), len(set(ids)), "ids repetidos")
            self.assertLessEqual((self.dist / PAGINAS[i]).stat().st_size, 60 * 1024)
            self.assertEqual(len(d.todos("h1")), 1)
            niveles = [int(n.tag[1]) for n in d.raiz.recorrer() if re.fullmatch(r"h[1-6]", n.tag)]
            self.assertEqual(niveles[0], 1)
            for a, b in zip(niveles, niveles[1:]):
                self.assertLessEqual(b, a + 1, "salto de encabezados: %s" % niveles)
            self.assertEqual([s for s in d.scripts() if s.attrs.get("type") != "application/ld+json"], [])
            for n in d.raiz.recorrer():
                self.assertNotIn("style", n.attrs)
                self.assertFalse([a for a in n.attrs if a.startswith("on")])
            estilos = d.estilos()
            self.assertEqual(len(estilos), 1)
            self.assertLessEqual(len(estilos[0].texto_crudo().encode("utf-8")), 12 * 1024)
            csp = [n for n in d.todos("meta") if n.attrs.get("http-equiv", "").lower() == "content-security-policy"]
            self.assertEqual(len(csp), 1)
            self.assertNotIn("'unsafe-inline'", csp[0].attrs["content"])
            main = d.uno("main")
            primero = next(n for n in d.uno("body").recorrer() if n.tag == "a")
            self.assertEqual(primero.attrs.get("href"), "#" + main.attrs.get("id", "?"))

    # ---- criterio 27: neutralidad y matices -----------------------------------------
    def test_c27_sin_superioridad_absoluta(self):
        for i in IDIOMAS:
            d = self.pag(i)
            conjunto = [d.texto_cuerpo(), d.titulo() or "", d.meta1(name="description") or ""]
            conjunto += cadenas(self.textos(i))
            for t in conjunto:
                m = SUPERIORIDAD.search(t)
                self.assertIsNone(m, "/%s/ afirma superioridad absoluta: %r" % (i, m and t[max(0, m.start() - 40):m.end() + 40]))

    def test_c27_matiz_de_motores_en_ambos_idiomas(self):
        exigidos = {
            "es": [r"Codex", r"sandbox", r"barrera", r"motor(es)? propios?"],
            "en": [r"Codex", r"sandbox", r"barrier", r"own engines?"],
        }
        for i, patrones in exigidos.items():
            cuerpo = self.pag(i).texto_cuerpo()
            for p in patrones:
                self.assertRegex(cuerpo, "(?i)" + p, "/%s/ sin el matiz de motores: %s" % (i, p))

    # ---- build falla con datos invalidos ------------------------------------------
    def _copia(self):
        repo = Path(tempfile.mkdtemp(prefix="copia-", dir=str(self.tmp)))
        (repo / "src" / "dixi_tower").mkdir(parents=True)
        shutil.copy(REPO / "src" / "dixi_tower" / "__init__.py", repo / "src" / "dixi_tower")
        shutil.copytree(SITE, repo / "site", ignore=shutil.ignore_patterns("_dist", "__pycache__"))
        return repo

    def test_c23_build_falla_con_esquema_invalido(self):
        self.assertTrue(DATOS.is_file(), "falta site/data/comparativa.json")
        base = self._copia()
        ok = construir(base / "salida-ok", raiz_repo=base)
        self.assertEqual(ok.returncode, 0, "la copia sin tocar debe construir: %s" % ok.stderr[-400:])

        def sin_fuente(d):
            for p in d["productos"]:
                for v in p["valores"].values():
                    if v["v"] != "desconocido":
                        v["fuentes"] = []
                        return

        def fuente_inexistente(d):
            for p in d["productos"]:
                for v in p["valores"].values():
                    if v["v"] != "desconocido":
                        v["fuentes"] = ["no-existe-esta-fuente"]
                        return

        def valor_invalido(d):
            d["productos"][0]["valores"][d["criterios"][0]]["v"] = "quizas"

        def verificado_malo(d):
            d["verificado"] = "28/11/2026"

        def consultado_malo(d):
            next(iter(d["fuentes"].values()))["consultado"] = "ayer"

        def fuente_http(d):
            next(iter(d["fuentes"].values()))["url"] = "http://inseguro.example"

        casos = {"sin_fuente": sin_fuente, "fuente_inexistente": fuente_inexistente,
                 "valor_invalido": valor_invalido, "verificado_malo": verificado_malo,
                 "consultado_malo": consultado_malo, "fuente_http": fuente_http}
        for nombre, mutar in casos.items():
            with self.subTest(nombre):
                repo = self._copia()
                ruta = repo / "site" / "data" / "comparativa.json"
                datos = cargar(ruta)
                mutar(datos)
                ruta.write_text(json.dumps(datos, ensure_ascii=False, indent=2), encoding="utf-8")
                r = construir(repo / "salida", raiz_repo=repo)
                self.assertNotEqual(r.returncode, 0, "el build debe fallar: %s" % nombre)

    def test_c23_build_falla_si_los_catalogos_difieren(self):
        self.assertTrue((SITE / "locales" / "comparativa.en.json").is_file(),
                        "falta site/locales/comparativa.en.json")
        repo = self._copia()
        ruta = repo / "site" / "locales" / "comparativa.en.json"
        datos = cargar(ruta)
        datos.pop("metodologia")
        ruta.write_text(json.dumps(datos, ensure_ascii=False, indent=2), encoding="utf-8")
        r = construir(repo / "salida", raiz_repo=repo)
        self.assertNotEqual(r.returncode, 0, "faltando una clave en en, el build debe fallar")


if __name__ == "__main__":
    unittest.main()
