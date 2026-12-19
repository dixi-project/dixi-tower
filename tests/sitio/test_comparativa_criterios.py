"""Criterios de la comparativa añadidos en diciembre de 2026 y corrección de «Revisión de diffs».

    python3 -m unittest discover -s tests/sitio

- «Revisión de diffs» de Dixi Tower es «si»: la pestaña Cambios del panel muestra los commits
  de la rama y el diff de cada archivo (desde el 2 de diciembre de 2026), con el manual y el
  CHANGELOG como fuentes.
- Tres criterios nuevos, en todos los productos y en los cinco idiomas: control por voz
  (`voz`), barreras fijas del agente (`barreras_fijas`) y local sin cuenta
  (`local_sin_cuenta`). Dixi Tower los cumple, con fuentes propias.
- Cada criterio nuevo tiene nombre y ayuda traducidos y distintos entre idiomas, y su columna
  aparece en la tabla de cada página.

El resto de reglas (esquema, fuentes por celda, notas, neutralidad, pesos) ya lo cubre
test_comparativa.py.
"""
import json
import subprocess
import sys
import tempfile
import shutil
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SITE = REPO / "site"
IDIOMAS = tuple(json.loads((SITE / "sitio.json").read_text(encoding="utf-8"))["idiomas"])
NUEVOS = ("voz", "barreras_fijas", "local_sin_cuenta")
PAGINAS = {"es": "es/comparativa/index.html", "en": "en/comparison/index.html",
           "pt": "pt/comparativo/index.html", "fr": "fr/comparatif/index.html",
           "de": "de/vergleich/index.html"}


def datos():
    return json.loads((SITE / "data" / "comparativa.json").read_text(encoding="utf-8"))


def textos(idioma):
    return json.loads((SITE / "locales" / ("comparativa.%s.json" % idioma)).read_text(encoding="utf-8"))


def dixi():
    return next(p for p in datos()["productos"] if p["id"] == "dixi-tower")


class CriteriosNuevos(unittest.TestCase):
    def test_criterios_nuevos_en_los_datos(self):
        crit = datos()["criterios"]
        for c in NUEVOS:
            self.assertIn(c, crit)

    def test_todos_los_productos_traen_los_criterios_nuevos(self):
        for p in datos()["productos"]:
            for c in NUEVOS:
                with self.subTest(producto=p["id"], criterio=c):
                    self.assertIn(c, p["valores"])

    def test_dixi_tower_cumple_los_criterios_nuevos(self):
        valores = dixi()["valores"]
        fuentes = datos()["fuentes"]
        for c in NUEVOS:
            with self.subTest(criterio=c):
                self.assertEqual(valores[c]["v"], "si")
                self.assertTrue(valores[c]["fuentes"])
                for f in valores[c]["fuentes"]:
                    self.assertTrue(f.startswith("dt-"), "%s: fuente propia esperada, no %s" % (c, f))
                    self.assertIn(f, fuentes)

    def test_nombre_y_ayuda_traducidos(self):
        for c in NUEVOS:
            for campo in ("nombre", "ayuda"):
                vals = []
                for i in IDIOMAS:
                    with self.subTest(criterio=c, campo=campo, idioma=i):
                        v = textos(i)["criterios"][c][campo]
                        self.assertTrue(v.strip())
                        vals.append(v)
                self.assertEqual(len(set(vals)), len(vals), "%s.%s repetido entre idiomas" % (c, campo))


class RevisionDiffs(unittest.TestCase):
    def test_dixi_tower_revisa_diffs(self):
        cel = dixi()["valores"]["revision_diffs"]
        self.assertEqual(cel["v"], "si")
        self.assertIn("dt-manual", cel["fuentes"])

    def test_nota_ya_no_manda_al_pull_request(self):
        for i in IDIOMAS:
            with self.subTest(idioma=i):
                nota = textos(i).get("notas", {}).get("dixi-tower.revision_diffs", "")
                self.assertNotIn("pull request", nota.lower())


class Paginas(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="dixi-comparativa-"))
        r = subprocess.run([sys.executable, str(SITE / "build.py"), "--out", str(cls.tmp / "out")],
                           capture_output=True, text=True)
        if r.returncode != 0:
            raise AssertionError("el build falló:\n%s%s" % (r.stdout, r.stderr))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_columnas_en_cada_pagina(self):
        for i in IDIOMAS:
            html = (self.tmp / "out" / PAGINAS[i]).read_text(encoding="utf-8")
            for c in NUEVOS:
                with self.subTest(idioma=i, criterio=c):
                    self.assertIn(textos(i)["criterios"][c]["nombre"], html)

    def test_peso_por_debajo_de_80_kb(self):
        for i in IDIOMAS:
            with self.subTest(idioma=i):
                self.assertLessEqual((self.tmp / "out" / PAGINAS[i]).stat().st_size, 80 * 1024)


if __name__ == "__main__":
    unittest.main()
