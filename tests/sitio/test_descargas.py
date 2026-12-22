"""Descargas de las apps de escritorio en la portada del sitio.

    python3 -m unittest discover -s tests/sitio

La sección «Instalar» de cada portada ofrece la app de macOS (.dmg) y la de
Linux (.deb y AppImage) con enlaces directos a los archivos de una release, y
el comando de Homebrew. Los enlaces usan la versión de la última release
publicada, que el workflow del sitio pasa con `--version-apps`: el sitio se
publica al integrar el cambio de versión, antes de que exista la release, y un
enlace con la versión nueva estaría roto hasta entonces. Con
`--version-apps ninguna` (la última release no tiene las apps) el bloque no sale.

El instalador de Windows (`DixiTower-<versión>-setup.exe`) va aparte, con
`--version-windows`: la última release que lo tenga, o `ninguna` para no
ofrecerlo. Sin argumento, la misma versión que las demás apps.

Construye el sitio sobre una copia temporal de `site/`, como
test_bloque_desarrollo.py; no toca `site/` ni sus datos reales.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SITE = REPO / "site"
IDIOMAS = tuple(json.loads((SITE / "sitio.json").read_text(encoding="utf-8"))["idiomas"])
DESCARGAS = "https://github.com/dixi-project/dixi-tower/releases/download/"
ANCLA = 'id="desktop-app"'
BREW = "brew install --cask dixi-tower"


def version_paquete():
    fuente = (REPO / "src" / "dixi_tower" / "__init__.py").read_text(encoding="utf-8")
    return re.search(r'__version__\s*=\s*"([^"]+)"', fuente).group(1)


def enlaces(version):
    base = "%sv%s/" % (DESCARGAS, version)
    return (base + "DixiTower-%s.dmg" % version,
            base + "dixi-tower-app_%s_all.deb" % version,
            base + "DixiTower-%s-x86_64.AppImage" % version)


def enlace_windows(version):
    return "%sv%s/DixiTower-%s-setup.exe" % (DESCARGAS, version, version)


class Descargas(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="dixi-sitio-descargas-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        shutil.copytree(SITE, self.tmp / "site",
                        ignore=shutil.ignore_patterns("_dist", "__pycache__"))
        version = self.tmp / "src" / "dixi_tower"
        version.mkdir(parents=True)
        shutil.copy(REPO / "src" / "dixi_tower" / "__init__.py", version / "__init__.py")

    def _build(self, *extra):
        out = self.tmp / "out"
        return subprocess.run([sys.executable, str(self.tmp / "site" / "build.py"),
                               "--out", str(out), *extra], capture_output=True, text=True), out

    def _portadas(self, *extra):
        r, out = self._build(*extra)
        self.assertEqual(r.returncode, 0, "el build falló:\n%s%s" % (r.stdout, r.stderr))
        return {i: (out / i / "index.html").read_text(encoding="utf-8") for i in IDIOMAS}

    def test_sin_argumento_usa_la_version_del_paquete(self):
        for idioma, html in self._portadas().items():
            with self.subTest(idioma=idioma):
                self.assertIn(ANCLA, html)
                for url in enlaces(version_paquete()):
                    self.assertIn('href="%s"' % url, html)
                self.assertIn(BREW, html)
                self.assertIn("brew trust --tap dixi-project/dixi-tower", html)

    def test_version_apps_manda_sobre_la_del_paquete(self):
        for idioma, html in self._portadas("--version-apps", "0.5.8").items():
            with self.subTest(idioma=idioma):
                for url in enlaces("0.5.8"):
                    self.assertIn('href="%s"' % url, html)
                self.assertNotIn("%sv%s/" % (DESCARGAS, version_paquete()), html)

    def test_enlace_a_todos_los_archivos_de_la_release(self):
        url = "https://github.com/dixi-project/dixi-tower/releases/tag/v0.5.8"
        for idioma, html in self._portadas("--version-apps", "0.5.8").items():
            with self.subTest(idioma=idioma):
                self.assertIn('href="%s"' % url, html)

    def test_ninguna_quita_el_bloque(self):
        for idioma, html in self._portadas("--version-apps", "ninguna").items():
            with self.subTest(idioma=idioma):
                self.assertNotIn(ANCLA, html)
                self.assertNotIn(DESCARGAS, html)
                self.assertNotIn(BREW, html)

    def test_version_invalida_falla(self):
        for mala in ("latest", "v0.5.9", "0.5", "0.5.9\"><script>"):
            with self.subTest(version=mala):
                r, _ = self._build("--version-apps", mala)
                self.assertNotEqual(r.returncode, 0)

    def test_windows_por_defecto_con_la_version_de_las_apps(self):
        for idioma, html in self._portadas("--version-apps", "0.5.8").items():
            with self.subTest(idioma=idioma):
                self.assertIn('href="%s"' % enlace_windows("0.5.8"), html)
                self.assertIn('id="windows-app"', html)

    def test_version_windows_propia(self):
        for idioma, html in self._portadas("--version-apps", "0.5.8", "--version-windows", "0.5.20").items():
            with self.subTest(idioma=idioma):
                self.assertIn('href="%s"' % enlace_windows("0.5.20"), html)
                for url in enlaces("0.5.8"):
                    self.assertIn('href="%s"' % url, html)

    def test_windows_ninguna_quita_solo_windows(self):
        for idioma, html in self._portadas("--version-apps", "0.5.8", "--version-windows", "ninguna").items():
            with self.subTest(idioma=idioma):
                self.assertNotIn("-setup.exe", html)
                self.assertNotIn('id="windows-app"', html)
                for url in enlaces("0.5.8"):
                    self.assertIn('href="%s"' % url, html)

    def test_windows_sin_apps_se_ofrece_igual(self):
        for idioma, html in self._portadas("--version-apps", "ninguna", "--version-windows", "0.5.20").items():
            with self.subTest(idioma=idioma):
                self.assertIn('href="%s"' % enlace_windows("0.5.20"), html)
                self.assertNotIn(".dmg", html)

    def test_version_windows_invalida_falla(self):
        r, _ = self._build("--version-windows", "0.5\"><x>")
        self.assertNotEqual(r.returncode, 0)

    def test_textos_traducidos_en_cada_idioma(self):
        claves = ("titulo", "intro", "macos", "deb", "appimage", "brew", "todas", "windows", "windows_nota")
        cats = {i: json.loads((SITE / "locales" / ("%s.json" % i)).read_text(encoding="utf-8"))
                for i in IDIOMAS}
        for i in IDIOMAS:
            for k in claves:
                with self.subTest(idioma=i, clave=k):
                    self.assertTrue(cats[i]["instalar"]["app"][k].strip())
        for k in ("titulo", "intro"):
            textos = [cats[i]["instalar"]["app"][k] for i in IDIOMAS]
            self.assertEqual(len(set(textos)), len(textos), "instalar.app.%s repetido entre idiomas" % k)


class Workflows(unittest.TestCase):
    def test_sitio_pasa_la_version_de_la_ultima_release(self):
        wf = (REPO / ".github" / "workflows" / "sitio.yml").read_text(encoding="utf-8")
        self.assertIn("gh release view", wf)
        self.assertIn("--version-apps", wf)
        self.assertIn("--version-windows", wf)
        self.assertIn("-setup.exe", wf)
        self.assertRegex(wf, r"(?m)^\s+GH_TOKEN: \$\{\{ github\.token \}\}")

    def test_la_release_vuelve_a_publicar_el_sitio(self):
        wf = (REPO / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
        self.assertRegex(wf, r"gh workflow run sitio\.yml[^\n]*--ref main")
        bloque = wf[wf.index("release-github:"):]
        self.assertRegex(bloque, r"actions: write")


if __name__ == "__main__":
    unittest.main()
