"""Pruebas de `propuestos.extraer()` y `propuestos.riesgos()` (src/dixi_tower/propuestos.py).

Funciones puras: reciben el texto de la consola de un agente (sin colores) y devuelven
los comandos que el agente propone al usuario en su ultimo turno. Las fixtures en
`fixtures/` son anonimizadas y reproducen la estructura de la TUI de Claude Code
(`⏺`, `⎿`, `❯`, cajas `────`, sangria de 2, cortes a mano cerca de 140 columnas).

Contrato que fijan estas pruebas (el developer debe respetarlo):

    extraer(texto, ancho, motor="claude") ->
        {"comandos": [{"texto": str, "riesgo": [str], "ejecutable": bool, "aviso": str | None}],
         "truncado": bool}
    riesgos(cmd) -> [str]

  * `aviso` es None, "copialo" (heredocs y bloques abiertos) o "completalo" (marcadores <x>).
  * Los motivos de riesgo son estas claves: rm, sudo, curl_sh, deploy, terraform, pulumi, cdk,
    kubectl, helm, git_push_force, git_reset_hard, git_clean, sql_destructivo, npm_publish,
    gh_merge, gh_release, dd, mkfs, chmod_777, ssh.
  * Un comando de varias lineas (heredoc, bucle) conserva sus saltos de linea en `texto`.
  * Al unir continuaciones (`\\` final, `&&`, `||`, `|`) y lineas cortadas se unen con un
    solo espacio; el texto nunca lleva espacios finales ni NBSP.

    python3 -m unittest discover -s tests/propuestos
"""
import os
import sys
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
SRC = os.environ.get("DIXI_TOWER_SRC") or os.path.join(AQUI, "..", "..", "src", "dixi_tower")
sys.path.insert(0, os.path.abspath(SRC))

try:
    import propuestos  # noqa: E402
    ERROR_IMPORT = None
except ImportError as e:   # sin el modulo cada prueba falla por separado, con su nombre
    propuestos, ERROR_IMPORT = None, e

FIXTURES = os.path.join(AQUI, "fixtures")
CLAVES = {"texto", "riesgo", "ejecutable", "aviso"}
MOTIVOS = {"rm", "sudo", "curl_sh", "deploy", "terraform", "pulumi", "cdk", "kubectl", "helm", "git_push_force",
           "git_reset_hard", "git_clean", "sql_destructivo", "npm_publish", "gh_merge", "gh_release", "dd",
           "mkfs", "chmod_777", "ssh"}


def fixture(nombre):
    with open(os.path.join(FIXTURES, nombre), encoding="utf-8") as f:
        return f.read()


class ConModulo(unittest.TestCase):
    def setUp(self):
        if propuestos is None:
            self.fail(f"falta src/dixi_tower/propuestos.py ({ERROR_IMPORT})")


class Base(ConModulo):
    def extraer(self, nombre, ancho=140, **kw):
        res = propuestos.extraer(fixture(nombre), ancho, **kw)
        self.assertEqual(set(res), {"comandos", "truncado"}, res)
        for c in res["comandos"]:
            self.assertEqual(set(c), CLAVES, c)
            self.assertIsInstance(c["texto"], str)
            self.assertIsInstance(c["riesgo"], list)
            self.assertIsInstance(c["ejecutable"], bool)
            self.assertTrue(c["aviso"] is None or c["aviso"] in ("copialo", "completalo"), c)
            self.assertEqual(c["texto"], c["texto"].strip(), c)
            self.assertNotIn(" ", c["texto"])
            self.assertFalse(set(c["riesgo"]) - MOTIVOS, c)
        return res

    def textos(self, nombre, ancho=140, **kw):
        return [c["texto"] for c in self.extraer(nombre, ancho, **kw)["comandos"]]


class TestFixturesClaude(Base):
    def test_bloque_sin_cercas_con_sangria(self):
        res = self.extraer("claude_bloque_firmar.txt")
        self.assertEqual([c["texto"] for c in res["comandos"]], [
            "git config --global gpg.format ssh",
            "git config --global user.signingkey ~/.ssh/id_ed25519.pub",
            "git config --global commit.gpgsign true",
            "git config --global gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers",
            'echo "persona@example.com $(cat ~/.ssh/id_ed25519.pub)" > ~/.ssh/allowed_signers',
            'git commit --allow-empty -m "prueba de firma" && echo "firma ok"',
            "git log --show-signature -1",
            "git verify-commit HEAD",
            "git config --get commit.gpgsign",
        ])
        self.assertFalse(res["truncado"])
        for c in res["comandos"]:
            self.assertEqual((c["riesgo"], c["ejecutable"], c["aviso"]), ([], True, None), c)

    def test_lineas_cortadas_a_mano_se_unen(self):
        self.assertEqual(self.textos("claude_corte.txt"), [
            "gh pr view 123 --json title,body,headRefName,baseRefName,statusCheckRollup,reviewDecision "
            "--repo example-org/example-repoxxxxxxxxx && gh pr edit 123 --add-label ready --repo example-org/example-repo",
            "gh run view $(gh run list --branch agente/ejemplo-uno --limit 1 --json databaseId "
            "--jq '.[0].databaseId') --repo example-org/ejemplo --failed",
        ])

    def test_el_umbral_de_union_depende_del_ancho(self):
        # Con un ancho de 200 esas lineas no estaban cortadas por el motor: no se unen.
        unido = ("gh pr view 123 --json title,body,headRefName,baseRefName,statusCheckRollup,reviewDecision "
                 "--repo example-org/example-repoxxxxxxxxx && gh pr edit 123 --add-label ready --repo example-org/example-repo")
        self.assertNotIn(unido, self.textos("claude_corte.txt", 200))

    def test_herramientas_y_salidas_no_cuentan(self):
        # `⏺ Bash(npm ci …)` y su salida `⎿` (que repite «npm ci» y «git status») quedan fuera.
        self.assertEqual(self.textos("claude_herramientas.txt"), ["npm ci", "npm test -- --runInBand"])

    def test_solo_el_ultimo_turno(self):
        self.assertEqual(self.textos("claude_dos_turnos.txt"), ["git diff --stat", "git diff --name-only"])

    def test_texto_del_usuario_y_caja_de_entrada_no_cuentan(self):
        self.assertEqual(self.textos("claude_usuario.txt"), [])

    def test_prefijo_bang_en_linea_propia(self):
        self.assertEqual(self.textos("bang.txt"), ["gh auth login"])

    def test_nbsp_y_espacios_finales(self):
        self.assertEqual(self.textos("nbsp_espacios.txt"), ["git status", "git log --oneline -3", "git diff --stat"])


class TestFixturesGenericas(Base):
    def test_cercas_y_sesiones_de_consola_en_codex(self):
        res = self.extraer("cercas_codex.txt", motor="codex")
        self.assertEqual([c["texto"] for c in res["comandos"]], [
            "git diff --stat", "npm run lint",                    # ```bash
            "ls -la", "python3 -m unittest",                      # ```console: solo las lineas con «$ »
            "docker compose up -d", "cd packages/core",           # sin lenguaje: lo que pasa el filtro
        ])

    def test_heredoc_y_bucle_no_ejecutables(self):
        c = self.extraer("heredoc_bucle.txt")["comandos"]
        self.assertEqual(len(c), 3, c)
        self.assertEqual([l.strip() for l in c[0]["texto"].split("\n")],
                         ["cat > /tmp/ejemplo.txt <<'EOF'", "linea uno", "linea dos", "EOF"])
        self.assertEqual([l.strip() for l in c[1]["texto"].split("\n")], ["for f in *.md; do", 'echo "$f"', "done"])
        for x in c[:2]:
            self.assertEqual((x["ejecutable"], x["aviso"]), (False, "copialo"), x)
        self.assertEqual((c[2]["texto"], c[2]["ejecutable"], c[2]["aviso"]), ("git status --short", True, None))

    def test_continuaciones_con_barra_y_operadores(self):
        self.assertEqual(self.textos("continuacion_barra.txt"), [
            'docker run --rm -v "$PWD":/app -w /app node:20 npm test',
            'git add -A && git commit -m "wip"',
            "ls docs | wc -l",
        ])

    def test_marcadores_se_completan_antes_de_ejecutar(self):
        c = self.extraer("marcadores.txt")["comandos"]
        self.assertEqual([(x["texto"], x["ejecutable"], x["aviso"]) for x in c], [
            ("gh pr checkout <numero>", False, "completalo"),
            ("git switch -c <nombre-de-rama>", False, "completalo"),
            ("cat a.txt > b.txt", True, None),          # una redireccion no es un marcador
        ])

    def test_prosa_y_comandos_ambiguos(self):
        # «git es una herramienta…», «Make sure…», `make build`, `find the file…`, `open the settings…`,
        # `watch the logs…` y la frase con coma que empieza por «git» son prosa; los que traen rasgo de código, no.
        self.assertEqual(self.textos("prosa_ambigua.txt"), [
            "make -j4 test",
            'find . -name "*.py"',
            "open ./docs/index.html",
            "test -f README.md && echo ok",
            "time make -j4",
            "cd ~/proyectos/ejemplo",
        ])


class TestReglasGenerales(Base):
    def test_vacio(self):
        self.assertEqual(propuestos.extraer("", 140), {"comandos": [], "truncado": False})
        self.assertEqual(propuestos.extraer("\n\n  \n", 80), {"comandos": [], "truncado": False})

    def test_sin_marcador_de_usuario_se_lee_desde_el_principio(self):
        res = propuestos.extraer("⏺ Prueba:\n\n  git status\n", 140)
        self.assertEqual([c["texto"] for c in res["comandos"]], ["git status"])

    def test_duplicados_se_quitan_conservando_el_orden(self):
        res = propuestos.extraer("⏺ Haz:\n\n  git status\n  git log\n  git status\n", 140)
        self.assertEqual([c["texto"] for c in res["comandos"]], ["git status", "git log"])

    def test_maximo_30_y_truncado(self):
        lineas = "".join(f"  echo n{i}\n" for i in range(35))
        res = propuestos.extraer("⏺ Haz:\n\n" + lineas, 140)
        self.assertEqual(len(res["comandos"]), 30)
        self.assertEqual(res["comandos"][0]["texto"], "echo n0")
        self.assertEqual(res["comandos"][-1]["texto"], "echo n29")
        self.assertTrue(res["truncado"])
        exacto = propuestos.extraer("⏺ Haz:\n\n" + "".join(f"  echo n{i}\n" for i in range(30)), 140)
        self.assertEqual((len(exacto["comandos"]), exacto["truncado"]), (30, False))

    def test_el_riesgo_viaja_con_el_comando(self):
        res = propuestos.extraer("⏺ Limpia:\n\n  rm -rf build\n  ls -la\n", 140)
        c = res["comandos"]
        self.assertEqual([x["texto"] for x in c], ["rm -rf build", "ls -la"])
        self.assertIn("rm", c[0]["riesgo"])
        self.assertTrue(c[0]["ejecutable"])        # el riesgo no impide ejecutarlo: se avisa y se confirma
        self.assertEqual(c[1]["riesgo"], [])

    def test_python39(self):
        # El motor corre en Python 3.9 en macOS: sin sintaxis nueva en el modulo.
        import ast
        ruta = os.path.join(os.path.dirname(propuestos.__file__), "propuestos.py")
        with open(ruta, encoding="utf-8") as f:
            ast.parse(f.read(), ruta, feature_version=(3, 9))


class TestRiesgos(ConModulo):
    def test_tabla(self):
        with open(os.path.join(FIXTURES, "riesgos.txt"), encoding="utf-8") as f:
            filas = [l.rstrip("\n") for l in f if l.strip() and not l.startswith("#")]
        self.assertGreater(len(filas), 40)
        for fila in filas:
            cmd, _, esperado = fila.partition("\t")
            esperados = {m for m in esperado.strip().split(",") if m}
            got = propuestos.riesgos(cmd)
            self.assertIsInstance(got, list, cmd)
            if esperados:
                self.assertTrue(esperados <= set(got), f"{cmd!r}: esperado {esperados}, obtenido {got}")
            else:
                self.assertEqual(got, [], f"{cmd!r} no es de riesgo")
            self.assertFalse(set(got) - MOTIVOS, f"{cmd!r}: motivos desconocidos {got}")

    def test_sin_duplicados_y_varios_motivos(self):
        got = propuestos.riesgos("sudo rm -rf /var/cache/ejemplo")
        self.assertEqual(sorted(set(got)), sorted(got))
        self.assertTrue({"sudo", "rm"} <= set(got), got)


if __name__ == "__main__":
    unittest.main()
