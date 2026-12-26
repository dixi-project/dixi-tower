"""El sitio anuncia el uso desde el celular (entrega 1e de docs/movil.md).

    python3 -m unittest discover -s tests/sitio -p 'test_celular.py'

Contrato:
- `site/data/funciones.json` tiene la función `celular` (publicada o sin publicar: mientras no
  salga en PyPI lleva la insignia «en desarrollo»), con título y texto en los cinco idiomas. El
  texto nombra Tailscale y dice que integrar un PR no se puede desde el celular.
- Cada portada construida trae una sola tarjeta `data-funcion="celular"` con ese título.
- Comparativa: dixi-tower.remoto_movil pasa de «No» a «Parcial» (es una página web instalable por
  tu red privada, no una app de las tiendas ni un servicio en la nube), con fuentes dt-manual y
  dt-uso. Mientras la función `celular` esté sin publicar, la celda lleva `en_desarrollo`.
- La nota dixi-tower.remoto_movil, en los cinco idiomas, nombra Tailscale y ya no dice que hoy es
  solo local; la lista de limitaciones ya no dice que no hay acceso remoto ni móvil.
- Las fuentes dt-manual y dt-uso se consultaron el día del cambio o después.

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
ID = "celular"
SOLO_LOCAL = {"es": "Hoy solo local", "en": "Local only today", "pt": "Só local por enquanto",
              "fr": "Uniquement local aujourd'hui", "de": "Derzeit nur lokal"}
SIN_MOVIL = {"es": "sin acceso remoto ni móvil", "en": "no remote or mobile access",
             "pt": "não oferece acesso remoto nem pelo celular", "fr": "aucun accès à distance ni mobile",
             "de": "keinen Remote- oder mobilen Zugriff"}
# Cómo dice cada idioma que integrar un PR no se hace desde el celular.
INTEGRAR = {"es": "integrar", "en": "merg", "pt": "integrar", "fr": "fusionner", "de": "zusammenführen"}


def _json(*partes):
    return json.loads(SITE.joinpath(*partes).read_text(encoding="utf-8"))


def _funcion():
    return [f for f in _json("data", "funciones.json")["funciones"] if f["id"] == ID]


class TarjetaCelular(unittest.TestCase):
    def test_funcion_en_los_datos(self):
        funciones = _funcion()
        self.assertEqual(len(funciones), 1, "falta la función %s en funciones.json" % ID)
        self.assertIn(funciones[0]["estado"], ("publicado", "sin_publicar"))

    def test_textos_en_cada_idioma(self):
        es = _json("locales", "es.json")["funciones"].get(ID, {})
        for i in IDIOMAS:
            t = _json("locales", "%s.json" % i)["funciones"].get(ID)
            self.assertTrue(t and t.get("titulo") and t.get("texto"), "/%s/ sin título o texto" % i)
            self.assertIn("Tailscale", t["texto"], "/%s/" % i)
            self.assertIn(INTEGRAR[i], t["texto"].lower(), "/%s/ no dice que no se integra desde el celular" % i)
            if i != "es":
                self.assertNotEqual(t["titulo"], es.get("titulo"), "/%s/ título sin traducir" % i)
                self.assertNotEqual(t["texto"], es.get("texto"), "/%s/ texto sin traducir" % i)

    def test_tarjeta_en_cada_portada(self):
        funciones = _funcion()
        self.assertEqual(len(funciones), 1)
        tmp = Path(tempfile.mkdtemp(prefix="dixi-sitio-celular-"))
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        out = tmp / "dist"
        r = subprocess.run([sys.executable, str(SITE / "build.py"), "--out", str(out)],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, "el build falló:\n%s%s" % (r.stdout, r.stderr))
        for i in IDIOMAS:
            pagina = (out / i / "index.html").read_text(encoding="utf-8")
            self.assertEqual(pagina.count('data-funcion="%s"' % ID), 1, "/%s/" % i)
            titulo = _json("locales", "%s.json" % i)["funciones"][ID]["titulo"]
            self.assertIn(html.escape(titulo, quote=False), pagina, "/%s/ sin el título de la tarjeta" % i)


class ComparativaCelular(unittest.TestCase):
    def setUp(self):
        self.datos = _json("data", "comparativa.json")
        self.celda = next(p for p in self.datos["productos"] if p["id"] == "dixi-tower")["valores"]["remoto_movil"]

    def test_valor_parcial_con_fuentes(self):
        self.assertEqual(self.celda["v"], "parcial")
        self.assertTrue({"dt-manual", "dt-uso"} <= set(self.celda["fuentes"]))

    def test_en_desarrollo_mientras_no_se_publique(self):
        funciones = _funcion()
        self.assertEqual(len(funciones), 1)
        if funciones[0]["estado"] == "sin_publicar":
            self.assertEqual(self.celda.get("estado"), "en_desarrollo")
        else:
            self.assertNotIn("estado", self.celda)

    def test_fuentes_consultadas_al_dia(self):
        for f in ("dt-manual", "dt-uso"):
            self.assertGreaterEqual(self.datos["fuentes"][f]["consultado"], "2026-12-25", f)

    def test_nota_y_limitaciones_en_cinco_idiomas(self):
        for i in IDIOMAS:
            textos = _json("locales", "comparativa.%s.json" % i)
            nota = textos["notas"]["dixi-tower.remoto_movil"]
            self.assertIn("Tailscale", nota, i)
            self.assertNotIn(SOLO_LOCAL[i], nota, i)
            for limitacion in textos["limitaciones"]:
                self.assertNotIn(SIN_MOVIL[i], limitacion, i)


if __name__ == "__main__":
    unittest.main()
