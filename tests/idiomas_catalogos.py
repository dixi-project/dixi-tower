"""Catálogos del panel en 5 idiomas (es, en, pt, fr, de).

Contrato fijado:
- `mensajes.IDIOMAS == ("es", "en", "pt", "fr", "de")`, definido solo ahí; `panel.IDIOMAS` es el mismo objeto.
- `src/dixi_tower/locales/{es,en,pt,fr,de}.json`: mismas claves, sin vacíos; incluyen
  `idioma_nombre` (endónimo), `idioma_etiqueta` y `voz_locale`.
- `comandos.json`: cada comando con `es`, `en`, `pt`, `fr`, `de`.
- `locales/mensajes.{pt,fr,de}.json`: {clave: texto} con claves de `mensajes.CATALOGO`
  y los mismos placeholders `{x}` que el inglés; `t()` respalda por clave en `en`.
- `worker-prompt.en.md` pide responder en el idioma de DIXI_TOWER_LANG.

  python3 -m unittest tests/idiomas_catalogos.py   (o discover -s tests -p 'idiomas_catalogos.py')
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "src", "dixi_tower")
SRC = os.path.abspath(SRC)
IDIOMAS = ("es", "en", "pt", "fr", "de")
NUEVOS = ("pt", "fr", "de")
VOZ = {"es": "es-ES", "en": "en-US", "pt": "pt-BR", "fr": "fr-FR", "de": "de-DE"}
PLACEHOLDER = re.compile(r"\{(\w+)\}")


def cargar(*partes):
    with open(os.path.join(SRC, *partes), encoding="utf-8") as f:
        return json.load(f)


def en_subproceso(codigo, entorno=None, directorio=SRC, timeout=30):
    """Ejecuta Python (-B -I no: necesita el directorio) en `directorio` y devuelve stdout."""
    env = {k: v for k, v in os.environ.items() if not k.startswith(("DIXI_", "LC_")) and k != "LANG"}
    env["LANG"] = "en_US.UTF-8"
    env.update(entorno or {})
    r = subprocess.run([sys.executable, "-B", "-c", codigo], cwd=directorio, env=env,
                       capture_output=True, text=True, timeout=timeout)
    if r.returncode:
        raise AssertionError(r.stderr.strip()[-600:])
    return r.stdout.strip()


class PruebasIdiomas(unittest.TestCase):
    def test_idiomas_en_un_solo_lugar(self):
        out = en_subproceso("import mensajes, panel; print(mensajes.IDIOMAS == %r, panel.IDIOMAS is mensajes.IDIOMAS)" % (IDIOMAS,))
        self.assertEqual(out, "True True")
        # No se redefine en otros módulos del panel.
        for nombre in os.listdir(SRC):
            if nombre.endswith(".py") and nombre != "mensajes.py":
                with open(os.path.join(SRC, nombre), encoding="utf-8") as f:
                    self.assertIsNone(re.search(r'^IDIOMAS\s*=\s*[\(\[]', f.read(), re.M), f"IDIOMAS redefinido en {nombre}")

    def test_paridad_de_locales(self):
        base = cargar("locales", "es.json")
        for i in IDIOMAS:
            cat = cargar("locales", f"{i}.json")
            self.assertEqual(set(cat), set(base), f"claves de {i}: faltan {sorted(set(base) - set(cat))[:5]}, sobran {sorted(set(cat) - set(base))[:5]}")
            vacios = [k for k, v in cat.items() if not str(v).strip()]
            self.assertEqual(vacios, [], f"vacíos en {i}")

    def test_claves_de_idioma(self):
        for i in IDIOMAS:
            cat = cargar("locales", f"{i}.json")
            for clave in ("idioma_nombre", "idioma_etiqueta", "voz_locale"):
                self.assertIn(clave, cat, f"{i}: falta {clave}")
            self.assertEqual(cat["voz_locale"], VOZ[i])
        nombres = [cargar("locales", f"{i}.json")["idioma_nombre"] for i in IDIOMAS]
        self.assertEqual(len(set(nombres)), 5, nombres)

    def test_placeholders_de_locales(self):
        en = cargar("locales", "en.json")
        for i in IDIOMAS:
            cat = cargar("locales", f"{i}.json")
            for k, v in en.items():
                if isinstance(v, str) and k in cat:
                    self.assertEqual(sorted(PLACEHOLDER.findall(str(cat[k]))), sorted(PLACEHOLDER.findall(v)), f"{i}:{k}")

    def test_comandos_con_pt_fr_de(self):
        for motor, lista in cargar("comandos.json").items():
            if motor.startswith("_"):
                continue
            for c in lista:
                for i in IDIOMAS:
                    self.assertTrue(str(c.get(i, "")).strip(), f"{motor} {c['c']}: falta {i}")


class PruebasMensajes(unittest.TestCase):
    def test_idioma_desde_entorno(self):
        casos = {"pt_BR": "pt", "pt_BR.UTF-8": "pt", "fr_CA": "fr", "de_AT": "de", "es_MX": "es", "en_GB": "en", "it": "en", "it_IT.UTF-8": "en", "": "en"}
        for valor, esperado in casos.items():
            out = en_subproceso("import mensajes; print(mensajes.idioma())", {"DIXI_TOWER_LANG": valor} if valor else {})
            self.assertEqual(out, esperado, valor)

    def test_idioma_forzado(self):
        for i in IDIOMAS:
            self.assertEqual(en_subproceso(f"import mensajes; print(mensajes.idioma({i!r}))", {"DIXI_TOWER_LANG": "es"}), i)

    def test_capas_de_mensajes(self):
        for i in NUEVOS:
            capa = cargar("locales", f"mensajes.{i}.json")
            self.assertTrue(capa, f"capa {i} vacía")
            out = en_subproceso("import json, mensajes; print(json.dumps({k: list(v) for k, v in mensajes.CATALOGO.items()}))")
            catalogo = json.loads(out)
            self.assertLessEqual(set(capa), set(catalogo), f"{i}: claves fuera de CATALOGO: {sorted(set(capa) - set(catalogo))[:5]}")
            for k, v in capa.items():
                self.assertTrue(str(v).strip(), f"{i}:{k} vacío")
                self.assertEqual(sorted(PLACEHOLDER.findall(v)), sorted(PLACEHOLDER.findall(catalogo[k][1])), f"{i}:{k}")

    def test_t_usa_la_capa(self):
        for i in NUEVOS:
            capa = cargar("locales", f"mensajes.{i}.json")
            clave = sorted(capa)[0]
            valores = {n: n for n in PLACEHOLDER.findall(capa[clave])}
            esperado = capa[clave].format(**valores)
            out = en_subproceso(f"import mensajes; print(mensajes.t({clave!r}, {i!r}, **{valores!r}))")
            self.assertEqual(out, esperado, i)

    def test_t_cae_a_en_si_falta_la_clave(self):
        # Copia del paquete con una clave quitada de la capa fr: debe salir el texto en inglés.
        capa = cargar("locales", "mensajes.fr.json")
        clave = sorted(capa)[0]
        tmp = tempfile.mkdtemp(prefix="dixi-idiomas-")
        try:
            copia = os.path.join(tmp, "dixi_tower")
            shutil.copytree(SRC, copia, ignore=shutil.ignore_patterns("__pycache__"))
            capa.pop(clave)
            with open(os.path.join(copia, "locales", "mensajes.fr.json"), "w", encoding="utf-8") as f:
                json.dump(capa, f)
            codigo = f"import mensajes; print(mensajes.t({clave!r}, 'fr') == mensajes.t({clave!r}, 'en'))"
            self.assertEqual(en_subproceso(codigo, directorio=copia), "True")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_t_idioma_desconocido_cae_a_en(self):
        out = en_subproceso("import mensajes; k = next(iter(mensajes.CATALOGO)); print(mensajes.t(k, 'it') == mensajes.t(k, 'en'))")
        self.assertEqual(out, "True")


class PruebasAgente(unittest.TestCase):
    def test_worker_prompt_pide_responder_en_el_idioma(self):
        with open(os.path.join(SRC, "worker-prompt.en.md"), encoding="utf-8") as f:
            texto = f.read()
        self.assertIn("DIXI_TOWER_LANG", texto)
        self.assertRegex(texto, r"(?i)(repl|respond|answer)[^\n]*language[^\n]*DIXI_TOWER_LANG|DIXI_TOWER_LANG[^\n]*language")

    def test_no_hay_worker_prompt_por_idioma_nuevo(self):
        for i in NUEVOS:
            self.assertFalse(os.path.exists(os.path.join(SRC, f"worker-prompt.{i}.md")), i)
            self.assertFalse(os.path.exists(os.path.join(SRC, f"worker-prompt.autonoma.{i}.md")), i)


if __name__ == "__main__":
    unittest.main()
