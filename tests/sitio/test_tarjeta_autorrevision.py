"""La portada anuncia la autorrevisión del panel, publicada en 0.4.0.

    python3 -m unittest discover -s tests/sitio

Comprueba los datos y una construcción del sitio en un directorio temporal:

  - `funciones.json` tiene la función `autorrevision` como publicada;
  - cada catálogo de idioma le da título y texto propios (no copiados del español
    salvo en `es`) y el texto nombra `panel.log` y `dixi-tower doctor`, que es
    donde la persona comprueba que funciona;
  - cada portada construida trae una sola tarjeta `data-funcion="autorrevision"`
    con `data-estado="publicado"` y ese título.

Solo usa la biblioteca estándar y no toca `site/`.
"""
import html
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
ID = "autorrevision"


def _catalogo(idioma):
    return json.loads((SITE / "locales" / ("%s.json" % idioma)).read_text(encoding="utf-8"))


class TarjetaAutorrevision(unittest.TestCase):
    def test_funcion_publicada_en_los_datos(self):
        datos = json.loads((SITE / "data" / "funciones.json").read_text(encoding="utf-8"))
        funciones = [f for f in datos["funciones"] if f["id"] == ID]
        self.assertEqual(len(funciones), 1, "falta la función %s en funciones.json" % ID)
        self.assertEqual(funciones[0]["estado"], "publicado")

    def test_textos_en_cada_idioma(self):
        es = _catalogo("es")["funciones"].get(ID, {})
        for i in IDIOMAS:
            t = _catalogo(i)["funciones"].get(ID)
            self.assertTrue(t and t.get("titulo") and t.get("texto"), "/%s/ sin título o texto" % i)
            self.assertIn("panel.log", t["texto"], "/%s/" % i)
            self.assertIn("dixi-tower doctor", t["texto"], "/%s/" % i)
            if i != "es":
                self.assertNotEqual(t["titulo"], es.get("titulo"), "/%s/ título sin traducir" % i)
                self.assertNotEqual(t["texto"], es.get("texto"), "/%s/ texto sin traducir" % i)

    def test_tarjeta_en_cada_portada(self):
        tmp = Path(tempfile.mkdtemp(prefix="dixi-sitio-autorrevision-"))
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        out = tmp / "dist"
        r = subprocess.run([sys.executable, str(SITE / "build.py"), "--out", str(out)],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, "el build falló:\n%s%s" % (r.stdout, r.stderr))
        for i in IDIOMAS:
            pagina = (out / i / "index.html").read_text(encoding="utf-8")
            self.assertEqual(pagina.count('data-funcion="%s"' % ID), 1, "/%s/" % i)
            inicio = pagina.index('data-funcion="%s"' % ID)
            tarjeta = pagina[pagina.rindex("<li", 0, inicio):pagina.index("</li>", inicio)]
            self.assertIn('data-estado="publicado"', tarjeta, "/%s/" % i)
            titulo = _catalogo(i)["funciones"].get(ID, {}).get("titulo", "\0")
            self.assertTrue(titulo in tarjeta or html.escape(titulo, quote=False) in tarjeta,
                            "/%s/ la tarjeta no muestra su título" % i)


if __name__ == "__main__":
    unittest.main()
