"""El bloque «instalar desde GitHub» de la portada depende de que quede algo sin publicar.

    python3 -m unittest discover -s tests/sitio

`test_sitio.py` comprueba que el bloque aparece cuando hay funciones sin
publicar. Esta prueba cubre los dos sentidos a la vez construyendo el sitio
sobre una copia temporal de `site/`:

  - con todas las funciones publicadas, ninguna portada muestra el bloque
    (ni el ancla `#development` ni el comando `uv tool install git+…`);
  - con una sola función sin publicar, el bloque vuelve en todas las portadas.

Solo usa la biblioteca estándar y no toca `site/` ni sus datos reales.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SITE = REPO / "site"
IDIOMAS = tuple(json.loads((SITE / "sitio.json").read_text(encoding="utf-8"))["idiomas"])
ANCLA = 'id="development"'
COMANDO = "uv tool install git+https://github.com/dixi-project/dixi-tower"


def _funciones(datos):
    return datos["funciones"] if isinstance(datos, dict) else datos


class BloqueDesarrollo(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="dixi-sitio-bloque-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        # Misma forma que el repo: build.py lee ../src/dixi_tower/__init__.py.
        shutil.copytree(SITE, self.tmp / "site",
                        ignore=shutil.ignore_patterns("_dist", "__pycache__"))
        version = self.tmp / "src" / "dixi_tower"
        version.mkdir(parents=True)
        shutil.copy(REPO / "src" / "dixi_tower" / "__init__.py", version / "__init__.py")
        self.datos_ruta = self.tmp / "site" / "data" / "funciones.json"

    def _escribir_estados(self, sin_publicar):
        datos = json.loads(self.datos_ruta.read_text(encoding="utf-8"))
        for i, f in enumerate(_funciones(datos)):
            f["estado"] = "sin_publicar" if i < sin_publicar else "publicado"
        self.datos_ruta.write_text(json.dumps(datos, ensure_ascii=False, indent=2), encoding="utf-8")

    def _portadas(self, nombre):
        out = self.tmp / nombre
        r = subprocess.run([sys.executable, str(self.tmp / "site" / "build.py"), "--out", str(out)],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, "el build falló:\n%s%s" % (r.stdout, r.stderr))
        return {i: (out / i / "index.html").read_text(encoding="utf-8") for i in IDIOMAS}

    def test_sin_nada_por_publicar_no_hay_bloque(self):
        self._escribir_estados(sin_publicar=0)
        for idioma, pagina in self._portadas("todo-publicado").items():
            with self.subTest(idioma=idioma):
                self.assertFalse(ANCLA in pagina, "/%s/ muestra el bloque de GitHub sin nada por publicar" % idioma)
                self.assertFalse(COMANDO in pagina, "/%s/ ofrece instalar desde GitHub sin nada por publicar" % idioma)
                self.assertFalse('data-estado="sin_publicar"' in pagina, "/%s/ tiene tarjetas sin publicar" % idioma)

    def test_con_una_funcion_sin_publicar_vuelve_el_bloque(self):
        self._escribir_estados(sin_publicar=1)
        for idioma, pagina in self._portadas("una-sin-publicar").items():
            with self.subTest(idioma=idioma):
                self.assertEqual(pagina.count(ANCLA), 1, "/%s/ debe mostrar el bloque de GitHub una vez" % idioma)
                self.assertTrue(COMANDO in pagina, "/%s/ no ofrece instalar desde GitHub" % idioma)
                self.assertEqual(pagina.count('data-estado="sin_publicar"'), 1)


if __name__ == "__main__":
    unittest.main()
