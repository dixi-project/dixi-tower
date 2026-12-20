"""Comparativa: «Issues externos» de Dixi Tower pasa a «Parcial» con la 0.5.10.

Dixi Tower 0.5.10 usa los issues abiertos de GitHub como encargos (campo «Issue de GitHub» en
«Nuevo agente», con «Closes #N» en el PR). No se integra con Linear ni Jira: por eso «Parcial» y
no «Sí». Contrato:
- `site/data/comparativa.json`: dixi-tower.issues = {"v": "parcial"} con fuentes dt-manual y
  dt-changelog (el manual y el CHANGELOG de la 0.5.10).
- `site/locales/comparativa.<idioma>.json`: la nota dixi-tower.issues, en los cinco idiomas,
  nombra GitHub, Linear y Jira y ya no dice que no se integra con GitHub Issues.

  python3 -m unittest discover -s tests/sitio -p 'test_comparativa_issues.py'
"""
import json
import os
import unittest

RAIZ = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
IDIOMAS = ("es", "en", "pt", "fr", "de")
NIEGA = {"es": "No se integra con GitHub Issues", "en": "does not integrate with GitHub Issues",
         "pt": "Não se integra ao GitHub Issues", "fr": "Ne s'intègre pas à GitHub Issues",
         "de": "Keine Anbindung an GitHub Issues"}


def cargar(*partes):
    with open(os.path.join(RAIZ, *partes), encoding="utf-8") as f:
        return json.load(f)


class IssuesDixiTower(unittest.TestCase):
    def test_valor_parcial_con_fuentes(self):
        datos = cargar("site", "data", "comparativa.json")
        dt = next(p for p in datos["productos"] if p["id"] == "dixi-tower")
        celda = dt["valores"]["issues"]
        self.assertEqual(celda["v"], "parcial")
        self.assertTrue({"dt-manual", "dt-changelog"} <= set(celda["fuentes"]))

    def test_nota_en_cinco_idiomas(self):
        for i in IDIOMAS:
            nota = cargar("site", "locales", f"comparativa.{i}.json")["notas"]["dixi-tower.issues"]
            for nombre in ("GitHub", "Linear", "Jira"):
                self.assertIn(nombre, nota, i)
            self.assertNotIn(NIEGA[i], nota, i)


if __name__ == "__main__":
    unittest.main()
