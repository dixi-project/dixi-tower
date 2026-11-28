#!/usr/bin/env python3
"""Generador del sitio publico estatico de Dixi Tower (solo biblioteca estandar).

    python3 site/build.py [--out site/_dist] [--base-url https://ejemplo.org]

Plantillas en site/plantillas, catalogos en site/locales/{es,en}.json y datos en
site/data. Marcadores: {{t:clave}} (catalogo, escapado; `codigo` en linea),
{{v:variable}} (valor escapado) y {{h:bloque}} (HTML ya generado). Una clave o
variable inexistente hace fallar el build. La salida es reproducible: sin fechas,
sin lastmod y con orden estable.
"""
import argparse
import base64
import hashlib
import html
import json
import re
import shutil
import sys
from pathlib import Path
from urllib.parse import urlsplit

SITIO = Path(__file__).resolve().parent
REPO = SITIO.parent
MARCADOR = re.compile(r"\{\{(t|v|h):([^}\s]+)\}\}")
MARCA_SALIDA = ".dixi-tower-sitio"


class ErrorSitio(Exception):
    pass


def leer_json(ruta):
    return json.loads(Path(ruta).read_text(encoding="utf-8"))


def aplanar(datos, prefijo=""):
    plano = {}
    for clave, valor in datos.items():
        if isinstance(valor, dict):
            plano.update(aplanar(valor, prefijo + clave + "."))
        else:
            plano[prefijo + clave] = valor
    return plano


def texto_catalogo(valor):
    partes = valor.split("`")
    if len(partes) % 2 == 0:
        raise ErrorSitio("comilla invertida sin cerrar en: %r" % valor)
    return "".join(
        "<code>%s</code>" % html.escape(p) if i % 2 else html.escape(p)
        for i, p in enumerate(partes))


def sin_marcas(valor):
    return valor.replace("`", "")


def hash_csp(texto):
    return "'sha256-%s'" % base64.b64encode(hashlib.sha256(texto.encode("utf-8")).digest()).decode()


def version_paquete():
    fuente = (REPO / "src" / "dixi_tower" / "__init__.py").read_text(encoding="utf-8")
    m = re.search(r'__version__\s*=\s*"([^"]+)"', fuente)
    if not m:
        raise ErrorSitio("no se encontro __version__ en src/dixi_tower/__init__.py")
    return m.group(1)


class Sitio:
    def __init__(self, base_url=None):
        self.cfg = leer_json(SITIO / "sitio.json")
        self.base = (base_url or self.cfg["base_url"]).rstrip("/")
        self.idiomas = self.cfg["idiomas"]
        self.defecto = self.cfg["idioma_por_defecto"]
        self.cat = {i: aplanar(leer_json(SITIO / "locales" / ("%s.json" % i))) for i in self.idiomas}
        self.version = version_paquete()
        self.css = (SITIO / "assets" / "sitio.css").read_text(encoding="utf-8")
        self.salida = {}  # ruta relativa -> bytes

    # ---- plantillas -------------------------------------------------------
    def plantilla(self, nombre):
        return (SITIO / "plantillas" / nombre).read_text(encoding="utf-8")

    def render(self, nombre, idioma, ctx):
        def sustituir(m):
            tipo, clave = m.groups()
            if tipo == "t":
                if clave not in self.cat[idioma]:
                    raise ErrorSitio("clave inexistente %r (catalogo %s, plantilla %s)" % (clave, idioma, nombre))
                return texto_catalogo(self.cat[idioma][clave])
            if clave not in ctx:
                raise ErrorSitio("variable inexistente %r (plantilla %s)" % (clave, nombre))
            return html.escape(ctx[clave]) if tipo == "v" else ctx[clave]
        return MARCADOR.sub(sustituir, self.plantilla(nombre))

    def t(self, idioma, clave):
        return texto_catalogo(self.cat[idioma][clave])

    def url(self, ruta):
        return self.base + ruta

    # ---- piezas -----------------------------------------------------------
    def documento(self, idioma, titulo, head_extra, cuerpo, script=None):
        estilo = "<style>%s</style>" % self.css
        csp = ["default-src 'self'", "img-src 'self'", "style-src %s" % hash_csp(self.css)]
        if script:
            csp.append("script-src %s" % hash_csp(script))
        csp += ["base-uri 'none'", "form-action 'none'"]
        return self.render("base.html", idioma, {
            "lang": idioma, "titulo": titulo, "csp": "; ".join(csp),
            "head_extra": head_extra, "estilo": estilo, "cuerpo": cuerpo})

    def rutas_repo(self, idioma):
        blob = self.cfg["urls"]["repo_blob"]
        docs = self.cfg["docs"][idioma]
        r = self.cfg["repo_rutas"]
        return {
            "url_manual": blob + docs["manual"], "url_uso": blob + docs["uso"],
            "url_changelog": blob + r["changelog"], "url_roadmap": blob + r["roadmap"],
            "url_licencia": blob + r["licencia"],
        }

    def tarjetas(self, idioma):
        funciones = leer_json(SITIO / "data" / "funciones.json")["funciones"]
        piezas = []
        for f in funciones:
            insignia = self.render("parciales/insignia.html", idioma, {}).strip() \
                if f["estado"] == "sin_publicar" else ""
            piezas.append(self.render("parciales/tarjeta.html", idioma, {
                "id": f["id"], "estado": f["estado"], "insignia": insignia,
                "titulo": self.t(idioma, f["titulo"]), "texto": self.t(idioma, f["texto"])}).strip())
        return "\n".join(piezas)

    def json_ld(self, idioma, url, imagen):
        datos = {
            "@context": "https://schema.org",
            "@type": "SoftwareApplication",
            "name": self.cfg["nombre"],
            "description": sin_marcas(self.cat[idioma]["meta.descripcion"]),
            "inLanguage": idioma,
            "url": url,
            "image": imagen,
            "applicationCategory": "DeveloperApplication",
            "operatingSystem": "macOS, Linux, Windows (WSL2)",
            "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
            "license": self.cfg["urls"]["licencia"],
            "downloadUrl": self.cfg["urls"]["pypi"],
            "softwareVersion": self.version,
            "sameAs": [self.cfg["urls"]["repo"]],
        }
        cuerpo = json.dumps(datos, ensure_ascii=False, sort_keys=True, indent=2).replace("</", "<\\/")
        return '<script type="application/ld+json">\n%s\n</script>' % cuerpo

    # ---- paginas ----------------------------------------------------------
    def pagina_idioma(self, pagina, idioma):
        otro = [i for i in self.idiomas if i != idioma][0]
        og = self.cfg["og_locale"]
        social = self.cfg["imagen_social"]
        imagen = self.url("/" + social["archivo"])
        url = self.url(pagina["ruta"][idioma])
        titulo = sin_marcas(self.cat[idioma][pagina["titulo"]])
        descripcion = sin_marcas(self.cat[idioma][pagina["descripcion"]])
        x_default = self.url("/") if pagina["id"] == "inicio" else self.url(pagina["ruta"][self.defecto])
        head = self.render("parciales/head-seo.html", idioma, {
            "descripcion": descripcion, "url": url,
            "url_es": self.url(pagina["ruta"]["es"]), "url_en": self.url(pagina["ruta"]["en"]),
            "url_defecto": x_default, "titulo": titulo, "imagen": imagen,
            "imagen_ancho": str(social["ancho"]), "imagen_alto": str(social["alto"]),
            "og_locale": og[idioma], "og_locale_alterno": og[otro],
            "jsonld": self.json_ld(idioma, url, imagen)}).rstrip()
        ctx = {
            "version": self.version, "url_repo": self.cfg["urls"]["repo"],
            "url_pypi": self.cfg["urls"]["pypi"], "ruta": pagina["ruta"][idioma],
            **self.rutas_repo(idioma)}
        captura = self.cfg["captura"][idioma]
        ctx["marca"] = self.plantilla("parciales/marca.html").strip()
        ctx["cabecera"] = self.render("parciales/cabecera.html", idioma, {
            **ctx, **{"actual_" + i: (' aria-current="page"' if i == idioma else "") for i in self.idiomas}}).rstrip()
        ctx["pie"] = self.render("parciales/pie.html", idioma, ctx).rstrip()
        ctx["captura"] = self.render("parciales/captura.html", idioma, {
            "webp": "/%s.webp" % captura["archivo"], "jpg": "/%s.jpg" % captura["archivo"],
            "ancho": str(captura["ancho"]), "alto": str(captura["alto"])}).rstrip()
        ctx["tarjetas"] = self.tarjetas(idioma)
        cuerpo = self.render(pagina["plantilla"], idioma, ctx).rstrip()
        self.salida[pagina["salida"][idioma]] = self.documento(idioma, titulo, head, cuerpo).encode("utf-8")

    def pagina_raiz(self):
        cfg = self.cfg["pagina_raiz"]
        js = self.plantilla(cfg["script"]).replace("__IDIOMAS__", json.dumps(self.idiomas)) \
            .replace("__DEFECTO__", self.defecto)
        script = "\n%s" % js
        head = self.render("parciales/head-raiz.html", self.defecto, {
            "url_es": self.url("/es/"), "url_en": self.url("/en/"), "url_defecto": self.url("/"),
            "ruta_defecto": "/%s/" % self.defecto, "script": "<script>%s</script>" % script}).rstrip()
        cuerpo = self.render(cfg["plantilla"], self.defecto, {
            "marca": self.plantilla("parciales/marca.html").strip()}).rstrip()
        self.salida["index.html"] = self.documento(
            self.defecto, cfg["titulo"], head, cuerpo, script=script).encode("utf-8")

    def pagina_404(self):
        cfg = self.cfg["pagina_404"]
        idiomas = "\n".join(
            self.render(cfg["parcial"], i, {"idioma": i, "ruta": "/%s/" % i}).strip() for i in self.idiomas)
        head = self.render("parciales/head-404.html", self.defecto, {}).rstrip()
        cuerpo = self.render(cfg["plantilla"], self.defecto, {
            "marca": self.plantilla("parciales/marca.html").strip(), "idiomas": idiomas}).rstrip()
        self.salida["404.html"] = self.documento(self.defecto, cfg["titulo"], head, cuerpo).encode("utf-8")

    def sitemap(self):
        lineas = ['<?xml version="1.0" encoding="UTF-8"?>',
                  '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" '
                  'xmlns:xhtml="http://www.w3.org/1999/xhtml">']
        for pagina in self.cfg["paginas"]:
            x_default = self.url("/") if pagina["id"] == "inicio" else self.url(pagina["ruta"][self.defecto])
            alternos = ["    <xhtml:link rel=\"alternate\" hreflang=\"%s\" href=\"%s\"/>" % (
                i, html.escape(self.url(pagina["ruta"][i]))) for i in self.idiomas]
            alternos.append("    <xhtml:link rel=\"alternate\" hreflang=\"x-default\" href=\"%s\"/>" % html.escape(x_default))
            for idioma in self.idiomas:
                lineas.append("  <url>")
                lineas.append("    <loc>%s</loc>" % html.escape(self.url(pagina["ruta"][idioma])))
                lineas.extend(alternos)
                lineas.append("  </url>")
        lineas.append("</urlset>")
        self.salida["sitemap.xml"] = ("\n".join(lineas) + "\n").encode("utf-8")

    def estaticos(self):
        robots = (SITIO / "static" / "robots.txt.tmpl").read_text(encoding="utf-8")
        self.salida["robots.txt"] = robots.replace("{{v:base_url}}", self.base).encode("utf-8")
        self.salida["CNAME"] = (urlsplit(self.base).hostname + "\n").encode("utf-8")
        activos = SITIO / "assets"
        for ruta in sorted(activos.rglob("*")):
            if ruta.is_file() and ruta.name != "sitio.css":
                self.salida["assets/" + ruta.relative_to(activos).as_posix()] = ruta.read_bytes()

    def construir(self):
        for pagina in self.cfg["paginas"]:
            for idioma in self.idiomas:
                self.pagina_idioma(pagina, idioma)
        self.pagina_raiz()
        self.pagina_404()
        self.sitemap()
        self.estaticos()

    def escribir(self, destino):
        destino = Path(destino).resolve()
        if destino == REPO or destino in REPO.parents or destino == SITIO:
            raise ErrorSitio("destino no permitido: %s" % destino)
        if destino.exists():
            if any(destino.iterdir()) and not (destino / MARCA_SALIDA).exists():
                raise ErrorSitio("%s no parece una salida anterior; no se borra" % destino)
            shutil.rmtree(destino)
        self.salida[MARCA_SALIDA] = b"Salida generada por site/build.py; se puede borrar y reconstruir.\n"
        for rel in sorted(self.salida):
            ruta = destino / rel
            ruta.parent.mkdir(parents=True, exist_ok=True)
            ruta.write_bytes(self.salida[rel])


def main(argv=None):
    ap = argparse.ArgumentParser(description="Construye el sitio publico de Dixi Tower.")
    ap.add_argument("--out", default=str(SITIO / "_dist"))
    ap.add_argument("--base-url", default=None)
    args = ap.parse_args(argv)
    try:
        sitio = Sitio(args.base_url)
        sitio.construir()
        sitio.escribir(args.out)
    except (ErrorSitio, OSError, KeyError, ValueError) as e:
        print("build.py: %s: %s" % (type(e).__name__, e), file=sys.stderr)
        return 1
    print("sitio construido en %s (%d archivos)" % (args.out, len(sitio.salida)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
