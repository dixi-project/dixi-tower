"""Robustez de `propuestos.extraer()`: asignaciones anidadas sin limite, margen de corte y variables sensibles.

    python3 -m unittest discover -s tests/propuestos
"""
import os
import sys
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_cortes import ZONA, pantalla  # noqa: E402
from test_propuestos import Base, propuestos  # noqa: E402


class TestRobustez(Base):
    def comandos(self, texto, ancho=140):
        return propuestos.extraer(texto, ancho)["comandos"]

    def medir(self, linea):
        t0 = time.monotonic()
        res = self.comandos(pantalla(["  " + linea]))
        self.assertLess(time.monotonic() - t0, 0.5)
        return res

    def test_01_asignacion_anidada_con_dolar_no_revienta(self):
        linea = "A=$(" * 600 + "ls" + ")" * 600
        self.assertGreater(len(linea), 2900)
        self.medir(linea)

    def test_02_asignacion_anidada_con_backticks_no_revienta(self):
        linea = "A=`" * 800 + "ls" + "`" * 800
        self.assertGreater(len(linea), 2300)
        self.medir(linea)

    def test_03_sustitucion_normal_sigue_detectandose(self):
        self.assertEqual([c["texto"] for c in self.comandos(pantalla(["  " + ZONA]))], [ZONA])

    def test_04_corte_a_ancho_exacto_con_url_lleva_espacio(self):
        url = "https://example.org/" + "a" * 80
        self.assertEqual(len(url), 100)
        relleno = "x" * (134 - 2 - len("echo ") - 1 - len(url))
        prev = "  echo " + relleno + " " + url
        self.assertEqual(len(prev), 134)
        sig = "--header=" + "b" * 40
        cmd = [c["texto"] for c in self.comandos(pantalla([prev, "  " + sig]))]
        self.assertEqual(cmd, [prev.strip() + " " + sig])


class TestVariableSensible(unittest.TestCase):
    def test_05_variables_sensibles(self):
        for cmd in ("PATH=/tmp/x", "export LD_PRELOAD=/tmp/x.so", "API_TOKEN=abc", "DYLD_INSERT_LIBRARIES=/x ls",
                    "export NODE_OPTIONS=--require=/x", "DB_PASSWORD=x", "PYTHONPATH=/x python3 a.py",
                    "PROMPT_COMMAND='ls'", "export AWS_SECRET_KEY=x"):
            self.assertIn("variable_sensible", propuestos.riesgos(cmd), cmd)

    def test_06_variables_normales(self):
        for cmd in ('REGION="us-east-1"', ZONA, "echo $PATH", "ls /usr/bin", "KEYBOARD=us", "TOKENS=3"):
            self.assertNotIn("variable_sensible", propuestos.riesgos(cmd), cmd)

    def test_07_locales_con_la_misma_clave(self):
        import json
        base = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "src", "dixi_tower", "locales")
        claves = []
        for idioma in ("es", "en"):
            with open(os.path.join(base, idioma + ".json"), encoding="utf-8") as f:
                claves.append(json.load(f))
        self.assertIn("riesgo_variable_sensible", claves[0])
        self.assertIn("riesgo_variable_sensible", claves[1])


if __name__ == "__main__":
    unittest.main()
