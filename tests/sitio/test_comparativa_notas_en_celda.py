"""Las notas de la comparativa van dentro de su celda, plegadas; sin sección «Notas» aparte.

    python3 -m unittest discover -s tests/sitio

Antes, cada celda con nota llevaba un enlace «nota N» a una lista al final de la tabla. Ahora:

- ninguna página de la comparativa tiene la sección `#notas` ni enlaces `#nota-…`;
- cada celda con nota lleva un `<details class="nota">` con un `<summary>` visible y, dentro,
  el texto completo de la nota, en los cinco idiomas;
- las celdas sin nota no llevan `<details>`.
"""
import html
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from html.parser import HTMLParser
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SITE = REPO / "site"
SITIO = json.loads((SITE / "sitio.json").read_text(encoding="utf-8"))
IDIOMAS = tuple(SITIO["idiomas"])
PAGINAS = next(p["salida"] for p in SITIO["paginas"] if p["id"] == "comparativa")


def leer(ruta):
    return json.loads(ruta.read_text(encoding="utf-8"))


class Celdas(HTMLParser):
    """Celdas de la tabla por producto, en orden: {producto: [html interior de cada td]}."""

    def __init__(self):
        super().__init__(convert_charrefs=False)
        self.filas, self.producto, self.td, self.prof = {}, None, None, 0

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "tr" and "data-producto" in a:
            self.producto = a["data-producto"]
            self.filas[self.producto] = []
        elif tag == "td" and self.producto:
            self.td, self.prof = [], 1
            return
        if self.td is not None:
            if tag == "td":
                self.prof += 1
            self.td.append(self.get_starttag_text())

    def handle_endtag(self, tag):
        if self.td is not None:
            if tag == "td":
                self.prof -= 1
                if self.prof == 0:
                    self.filas[self.producto].append("".join(self.td))
                    self.td = None
                    return
            self.td.append("</%s>" % tag)
        if tag == "tr":
            self.producto = None

    def handle_data(self, data):
        if self.td is not None:
            self.td.append(data)

    def handle_entityref(self, name):
        if self.td is not None:
            self.td.append("&%s;" % name)

    def handle_charref(self, name):
        if self.td is not None:
            self.td.append("&#%s;" % name)


def plano(fragmento):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", fragmento))).strip()


class NotasEnCelda(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="dixi-notas-"))
        r = subprocess.run([sys.executable, str(SITE / "build.py"), "--out", str(cls.tmp / "out")],
                           capture_output=True, text=True)
        if r.returncode != 0:
            raise AssertionError("el build falló:\n%s%s" % (r.stdout, r.stderr))
        cls.datos = leer(SITE / "data" / "comparativa.json")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def pagina(self, idioma):
        return (self.tmp / "out" / PAGINAS[idioma]).read_text(encoding="utf-8")

    def test_sin_seccion_de_notas_ni_enlaces(self):
        for i in IDIOMAS:
            doc = self.pagina(i)
            with self.subTest(idioma=i):
                self.assertNotIn('id="notas"', doc)
                self.assertNotIn('href="#nota-', doc)
                self.assertNotIn('id="nota-', doc)

    def test_cada_nota_dentro_de_su_celda(self):
        for i in IDIOMAS:
            notas = leer(SITE / "locales" / ("comparativa.%s.json" % i))["notas"]
            p = Celdas()
            p.feed(self.pagina(i))
            for prod in self.datos["productos"]:
                celdas = p.filas[prod["id"]]
                self.assertEqual(len(celdas), len(self.datos["criterios"]), prod["id"])
                for c, td in zip(self.datos["criterios"], celdas):
                    clave = "%s.%s" % (prod["id"], c)
                    with self.subTest(idioma=i, celda=clave):
                        if clave in notas:
                            m = re.search(r'<details class="nota"><summary>(.*?)</summary>(.*?)</details>', td, re.S)
                            self.assertTrue(m, "celda sin <details class=\"nota\">: %r" % td)
                            self.assertTrue(plano(m.group(1)), "summary vacío")
                            self.assertEqual(plano(m.group(2)), plano(html.escape(notas[clave])))
                        else:
                            self.assertNotIn("<details", td)


if __name__ == "__main__":
    unittest.main()
