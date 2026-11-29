"""Pruebas de cortes a mitad de token y asignaciones en `propuestos.extraer()`.

La TUI de Claude (Ink + wrap-ansi con `hard: true`) solo parte un token si es mas largo que todo
el ancho de contenido (`ancho - 2`, por la sangria de 2): rellena la linea hasta ese ancho y sigue
en la siguiente. Unir esas lineas con un espacio rompe el comando (`{"Name ":...}`,
`dixi-tower.ejemplo.co m`). Cuando el corte es suave (entre palabras) si hay un espacio.

Tambien fijan que `ZONE=$(comando)` en linea propia es un paso (y viene antes de quien usa
`$ZONE`), que una asignacion de prosa (`x=5 es el valor...`) no lo es, y que un comando con
comillas sin cerrar nunca sale ejecutable.

    python3 -m unittest discover -s tests/propuestos
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_propuestos import Base, propuestos  # noqa: E402

A = "a" + "ws"

JSON_DURO = (A + ' route53 change-resource-record-sets --hosted-zone-id "$ZONE" --change-batch '
             '\'{"Changes":[{"Action":"UPSERT","ResourceRecordSet":{"Name":"dixi-tower.example-project.com.",'
             '"Type":"CNAME","TTL":300,"ResourceRecords":[{"Value":"example-org.github.io"}]}}]}\'')
DOMINIO_DURO = (A + ' route53 change-resource-record-sets --change-batch \'{"Changes":[{"Action":"UPSERT",'
                '"ResourceRecordSet":{"Name":"dixi-tower.ejemplo1.com.","Type":"CNAME","TTL":300,'
                '"ResourceRecords":[{"Value":"example-org.github.io"}]}}]}\' --hosted-zone-id "$ZONE"')
ZONA = ("ZONE=$(" + A + " route53 list-hosted-zones-by-name --dns-name example-project.com "
        "--query 'HostedZones[0].Id' --output text)")


def tui(cmd, ancho):
    """Reparte `cmd` como la TUI: contenido de `ancho - 2` columnas, palabras enteras si caben y
    corte duro solo si el token es mas largo que todo el contenido. Devuelve lineas con sangria 2."""
    cols = ancho - 2
    filas = [""]
    for w in cmd.split(" "):
        cur = filas[-1]
        if len(cur) + (1 if cur else 0) + len(w) <= cols:
            filas[-1] = cur + (" " if cur else "") + w
            continue
        if len(w) > cols:
            if cur:
                filas[-1] = cur = cur + " "
            libre = cols - len(cur)
            if libre <= 0:
                filas.append("")
                libre = cols
            filas[-1] += w[:libre]
            w = w[libre:]
            while w:
                filas.append(w[:cols])
                w = w[cols:]
        else:
            filas.append(w)
    return ["  " + f.rstrip() for f in filas]


def pantalla(cuerpo, ancho=140):
    return ("❯ hazlo\n\n⏺ Ejecuta:\n\n" + "\n".join(cuerpo) + "\n\n"
            + "─" * ancho + "\n❯ \n" + "─" * ancho + "\n")


class TestCortes(Base):
    def comandos(self, texto, ancho=140):
        res = propuestos.extraer(texto, ancho)
        self.assertEqual(set(res), {"comandos", "truncado"}, res)
        return res["comandos"]

    def test_01_corte_duro_dentro_de_json(self):
        res = self.extraer("claude_corte_duro_json.txt")
        self.assertEqual([c["texto"] for c in res["comandos"]], [JSON_DURO])
        self.assertTrue(res["comandos"][0]["ejecutable"], res)
        self.assertNotIn('"Name ":', res["comandos"][0]["texto"])

    def test_02_corte_duro_dentro_de_un_dominio(self):
        textos = self.textos("claude_corte_duro_dominio.txt")
        self.assertEqual(textos, [DOMINIO_DURO])
        self.assertNotIn("co m", textos[0])

    def test_03_asignacion_con_sustitucion_es_un_paso_en_su_orden(self):
        textos = self.textos("claude_asignacion.txt")
        self.assertEqual(textos, [ZONA, 'echo "$ZONE"', 'REGION="us-east-1"'])
        self.assertLess(textos.index(ZONA), textos.index('echo "$ZONE"'))
        for t in textos:
            self.assertFalse(t.startswith(("x=5", "Cuando=")), textos)

    def test_04_corte_suave_con_tokens_largos_se_une_con_espacio(self):
        cmd = "curl -fsSL https://example.org/" + "a" * 90 + " --header=" + "b" * 50
        lineas = tui(cmd, 140)
        self.assertEqual(len(lineas), 2, lineas)
        self.assertEqual([len(x) for x in lineas], [123, 61], lineas)
        self.assertEqual([c["texto"] for c in self.comandos(pantalla(lineas))], [cmd])

    def test_05_tres_lineas_a_ancho_80(self):
        cmd = "echo " + "'{\"k\":\"" + "v" * 200 + "\"}'"
        lineas = tui(cmd, 80)
        self.assertEqual(len(lineas), 3, lineas)
        self.assertEqual(len(lineas[0]), 80, lineas)
        self.assertEqual(len(lineas[1]), 80, lineas)
        self.assertEqual([c["texto"] for c in self.comandos(pantalla(lineas, 80), 80)], [cmd])

    def test_06_a_ancho_200_no_se_pega_sin_espacio(self):
        # Las lineas miden 140 y el ancho real es 200: no hay corte duro (la linea no llega al
        # margen), asi que nunca se unen pegadas. (La condicion de union existente si las junta
        # con espacio porque el siguiente token, de 119 columnas, no cabe: 140+2+1+119 > 200.)
        for nombre in ("claude_corte_duro_json.txt", "claude_corte_duro_dominio.txt"):
            for c in self.extraer(nombre, 200)["comandos"]:
                self.assertNotEqual(c["texto"], JSON_DURO)
                self.assertNotEqual(c["texto"], DOMINIO_DURO)

    def test_07_comillas_abiertas_no_son_ejecutables(self):
        abiertas = self.comandos(pantalla(['  echo "hola']))
        self.assertEqual([c["texto"] for c in abiertas], ['echo "hola'])
        self.assertFalse(abiertas[0]["ejecutable"], abiertas)
        self.assertEqual(abiertas[0]["aviso"], "copialo")
        apostrofe = self.comandos(pantalla(['  git commit -m "it\'s ok"']))
        self.assertEqual([c["texto"] for c in apostrofe], ['git commit -m "it\'s ok"'])
        self.assertTrue(apostrofe[0]["ejecutable"], apostrofe)

    def test_08_asignacion_con_prosa_en_la_sustitucion_no_se_detecta(self):
        self.assertEqual(self.comandos(pantalla(["  ZONE=$(no sé qué poner)"])), [])


if __name__ == "__main__":
    unittest.main()
