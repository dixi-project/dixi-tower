"""Riesgo `reinicia_panel`: comandos propuestos que reinician o quitan el propio panel.

Caso real: el agente propuso `cd ~/projects/dixi-tower && ./dixi-tower servicio reiniciar`,
se ejecutó desde el panel y el navegador mostró «Sin conexión». El comando debe llevar su
etiqueta de riesgo para que «Marcar todos salvo los de riesgo» no lo seleccione.

    python3 -m unittest discover -s tests/propuestos
"""
import json
import os
import sys
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
SRC = os.environ.get("DIXI_TOWER_SRC") or os.path.join(AQUI, "..", "..", "src", "dixi_tower")
sys.path.insert(0, SRC)

import propuestos  # noqa: E402

REINICIAN = (
    "dixi-tower servicio reiniciar",
    "dixi-tower service restart",
    "cd ~/projects/dixi-tower && git pull --ff-only && ./dixi-tower servicio reiniciar",
    "uv tool upgrade dixi-tower && dixi-tower service restart",
    "~/projects/dixi-tower/dixi-tower servicio instalar",
    "dixi-tower service install",
    "dixi-tower servicio quitar",
    "dixi-tower service uninstall",
    "launchctl kickstart -k gui/501/com.dixi-project.dixi-tower",
    "launchctl bootout gui/$(id -u)/com.dixi-project.dixi-tower",
    "systemctl --user restart dixi-tower",
)
NO_REINICIAN = (
    "dixi-tower servicio estado",
    "dixi-tower service status",
    "dixi-tower status",
    "dixi-tower doctor",
    "uv tool install --force --reinstall ~/projects/dixi-tower",
    "cd ~/projects/dixi-tower && git pull --ff-only",
    "launchctl list | grep dixi",
    "launchctl kickstart -k gui/501/com.otra.cosa",
    "systemctl --user status dixi-tower",
    "echo servicio reiniciar",
)


class RiesgoReinicio(unittest.TestCase):
    def test_los_que_reinician_o_quitan_el_panel_llevan_el_riesgo(self):
        for cmd in REINICIAN:
            self.assertIn("reinicia_panel", propuestos.riesgos(cmd), cmd)

    def test_los_que_solo_consultan_o_instalan_no_lo_llevan(self):
        for cmd in NO_REINICIAN:
            self.assertNotIn("reinicia_panel", propuestos.riesgos(cmd), cmd)

    def test_el_motivo_esta_declarado(self):
        self.assertIn("reinicia_panel", propuestos.MOTIVOS)

    def test_el_riesgo_no_impide_ejecutarlo(self):
        r = propuestos.extraer("⏺ Corre esto:\n\n  dixi-tower servicio reiniciar\n  ls -la\n", 140)
        cmds = [c for c in r["comandos"] if "servicio reiniciar" in c["texto"]]
        self.assertEqual(len(cmds), 1, r)
        self.assertEqual((cmds[0]["riesgo"], cmds[0]["ejecutable"]), (["reinicia_panel"], True))

    def test_tiene_texto_en_los_cinco_idiomas(self):
        for i in ("es", "en", "pt", "fr", "de"):
            with open(os.path.join(SRC, "locales", f"{i}.json"), encoding="utf-8") as fh:
                cat = json.load(fh)
            self.assertTrue(cat.get("riesgo_reinicia_panel", "").strip(), i)
            self.assertTrue(cat.get("reconectando", "").strip(), i)


if __name__ == "__main__":
    unittest.main()
