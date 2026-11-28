"""Endurecimiento de `propuestos` y `shell` (revision del reviewer).

    python3 -m unittest discover -s tests/propuestos
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
SRC = os.environ.get("DIXI_TOWER_SRC") or os.path.join(AQUI, "..", "..", "src", "dixi_tower")
sys.path.insert(0, os.path.abspath(SRC))

import propuestos  # noqa: E402
import shell  # noqa: E402


def fixture(nombre):
    with open(os.path.join(AQUI, "fixtures", nombre), encoding="utf-8") as f:
        return f.read()


class SalidaDeHerramientas(unittest.TestCase):
    def test_mcp_y_web_search_no_se_proponen(self):
        res = propuestos.extraer(fixture("claude_mcp_websearch.txt"), 140)
        textos = [c["texto"] for c in res["comandos"]]
        self.assertEqual(textos, ["npm test"], textos)


class ArgumentoLiteral(unittest.TestCase):
    def test_escapa_punto_y_coma_final(self):
        self.assertEqual(shell.argumento_literal("echo uno;"), "echo uno\\;")
        self.assertEqual(shell.argumento_literal("find . -exec x {} \\;"), "find . -exec x {} \\\\;")

    def test_sin_punto_y_coma_final_no_cambia(self):
        for t in ("ls", "echo a;b", "echo ';' x", ";x"):
            self.assertEqual(shell.argumento_literal(t), t)


@unittest.skipUnless(shutil.which("tmux"), "sin tmux")
class TmuxPuntoYComa(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.sock = f"dixi-test-{os.getpid()}"
        self.salida = os.path.join(self.dir, "salida")
        self.orig = shell._tmux
        sock = self.sock
        shell._tmux = lambda *a: subprocess.run(("tmux", "-L", sock) + a, capture_output=True, text=True, timeout=5)
        subprocess.run(["tmux", "-L", sock, "-f", "/dev/null", "new-session", "-d", "-s", "t", "-x", "200", "-y", "20",
                        f"cat > {self.salida}"], check=True)

    def tearDown(self):
        shell._tmux = self.orig
        subprocess.run(["tmux", "-L", self.sock, "kill-server"], capture_output=True)
        shutil.rmtree(self.dir, ignore_errors=True)

    def llega(self, texto):
        self.assertTrue(shell.enviar_texto("t", texto))
        time.sleep(0.3)
        subprocess.run(["tmux", "-L", self.sock, "send-keys", "-t", "t", "C-d"], check=True)
        time.sleep(0.3)
        with open(self.salida, encoding="utf-8") as f:
            return f.read()

    def test_find_exec(self):
        t = "find /etc/hosts -exec echo {} \\;"
        self.assertEqual(self.llega(t), t + "\n")

    def test_punto_y_coma_simple(self):
        self.assertEqual(self.llega("echo uno;"), "echo uno;\n")


class TiempoRegex(unittest.TestCase):
    def medir(self, texto):
        t0 = time.time()
        propuestos.extraer(texto, 140)
        propuestos.extraer("```bash\n" + texto + "\n```", 140, motor="codex")
        propuestos.riesgos(texto)
        return time.time() - t0

    def test_push_repetido(self):
        self.assertLess(self.medir("git push " * 2000), 0.5)

    def test_linea_enorme(self):
        for base in ("a", "curl ", "git push -", "dd ", "rm ", "for x; do "):
            self.assertLess(self.medir((base * 100000)[:100000]), 0.5, base)

    def test_mas_de_4000_se_descarta(self):
        res = propuestos.extraer("```bash\necho " + "x" * 4000 + "\n```", 140, motor="codex")
        self.assertEqual(res["comandos"], [])
        res = propuestos.extraer("```bash\necho " + "x" * 3000 + "\n```", 140, motor="codex")
        self.assertEqual(len(res["comandos"]), 1)

    def test_push_forzado_sigue_detectado(self):
        for c in ("git push --force", "git -C x push -f origin main", "git push origin +main",
                  "echo a && git push --force-with-lease=x", "(git push -f)"):
            self.assertIn("git_push_force", propuestos.riesgos(c), c)
        for c in ("git push origin main", "git push", "git commit -m push -f"):
            self.assertNotIn("git_push_force", propuestos.riesgos(c), c)


class CaracteresDeFormato(unittest.TestCase):
    def test_texto_valido_rechaza_cf(self):
        for c in ("‮", "⁦", "⁩", "​", "‏", "﻿"):
            self.assertFalse(shell.texto_valido("ls " + c + "x"), repr(c))

    def test_texto_valido_acepta_normal(self):
        self.assertTrue(shell.texto_valido("echo ñandú"))

    def test_surrogates(self):
        self.assertFalse(shell.texto_valido("ls \ud800"))

    def test_extraer_no_propone_cf(self):
        res = propuestos.extraer("```bash\nls ‮txt.sh\necho ok\n```", 140, motor="codex")
        self.assertEqual([c["texto"] for c in res["comandos"]], ["echo ok"])


if __name__ == "__main__":
    unittest.main()
