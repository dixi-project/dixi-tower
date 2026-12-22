#!/usr/bin/env python3
"""Generador del sitio publico estatico de Dixi Tower (solo biblioteca estandar).

    python3 site/build.py [--out site/_dist] [--base-url https://ejemplo.org]

Plantillas en site/plantillas, catalogos en site/locales/{es,en}.json y datos en
site/data. Marcadores: {{t:clave}} (catalogo, escapado; `codigo` en linea),
{{v:variable}} (valor escapado) y {{h:bloque}} (HTML ya generado). Una clave o
variable inexistente hace fallar el build. La salida es reproducible: sin fechas,
sin lastmod y con orden estable.

La comparativa (paginas `comparativa`) solo existe si hay site/data/comparativa.json;
el build valida su esquema y los catalogos site/locales/comparativa.{es,en}.json y
falla (codigo 1) ante datos invalidos. La fecha de hoy solo sirve para rechazar
fechas futuras; nunca llega a la salida.
"""
import argparse
import base64
import datetime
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
VALORES = ("si", "no", "parcial", "desconocido", "texto")
CLAVE_VALOR = {"si": "comparativa.valor.si", "parcial": "comparativa.valor.parcial",
               "no": "comparativa.valor.no", "desconocido": "comparativa.valor.desconocido"}
ICONOS = {"si": "\u2713", "parcial": "\u25d0", "no": "\u2717", "desconocido": "?"}
ISO = re.compile(r"^\d{4}-\d{2}-\d{2}$")
IDENT = re.compile(r"^[a-z0-9][a-z0-9_-]*$")
SECCIONES_TEXTO = ("criterios", "notas", "productos", "meses", "formato_fecha", "aviso", "metodologia",
                   "correcciones", "fortalezas", "limitaciones", "para_quien")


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


def escapar(valor):
    # El apóstrofo no necesita escape: todos los atributos van entre comillas dobles.
    return html.escape(valor).replace("&#x27;", "'")


def texto_catalogo(valor):
    partes = valor.split("`")
    if len(partes) % 2 == 0:
        raise ErrorSitio("comilla invertida sin cerrar en: %r" % valor)
    return "".join(
        "<code>%s</code>" % escapar(p) if i % 2 else escapar(p)
        for i, p in enumerate(partes))


def sin_marcas(valor):
    return valor.replace("`", "")


def minificar_css(css):
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    css = re.sub(r"\s+", " ", css)
    css = re.sub(r"\s*([{};,>])\s*", r"\1", css)
    css = re.sub(r":\s+", ":", css)
    return css.replace(";}", "}").strip()


def hash_csp(texto):
    return "'sha256-%s'" % base64.b64encode(hashlib.sha256(texto.encode("utf-8")).digest()).decode()


def fecha_iso(valor, donde):
    if not isinstance(valor, str) or not ISO.match(valor):
        raise ErrorSitio("%s: fecha ISO (AAAA-MM-DD) invalida: %r" % (donde, valor))
    try:
        fecha = datetime.date.fromisoformat(valor)
    except ValueError:
        raise ErrorSitio("%s: fecha inexistente: %r" % (donde, valor))
    if fecha > datetime.date.today():
        raise ErrorSitio("%s: fecha en el futuro: %s" % (donde, valor))
    return fecha


def url_https(valor, donde):
    if not isinstance(valor, str) or not valor.startswith("https://") or not urlsplit(valor).hostname:
        raise ErrorSitio("%s: debe ser una URL https: %r" % (donde, valor))


def cadena(valor, donde):
    if not isinstance(valor, str) or not valor.strip():
        raise ErrorSitio("%s: cadena vacia o de tipo incorrecto" % donde)
    return valor


def rutas_json(valor, prefijo=""):
    res = set()
    if isinstance(valor, dict):
        for k, v in valor.items():
            res.add(prefijo + k)
            res |= rutas_json(v, prefijo + k + "/")
    elif isinstance(valor, list):
        res.add(prefijo + "[%d]" % len(valor))
        for i, v in enumerate(valor):
            res |= rutas_json(v, "%s[%d]/" % (prefijo, i))
    return res


def hojas_json(valor, donde):
    if isinstance(valor, str):
        cadena(valor, donde)
        if "`" in valor:
            raise ErrorSitio("%s: sin comillas invertidas en los textos de la comparativa" % donde)
    elif isinstance(valor, dict):
        for k, v in valor.items():
            hojas_json(v, donde + "." + k)
    elif isinstance(valor, list):
        for i, v in enumerate(valor):
            hojas_json(v, "%s[%d]" % (donde, i))
    else:
        raise ErrorSitio("%s: solo se admiten cadenas, listas y objetos" % donde)


def validar_comparativa(datos, textos):
    if not isinstance(datos, dict):
        raise ErrorSitio("comparativa.json: debe ser un objeto")
    fecha_iso(datos.get("verificado"), "comparativa.json verificado")
    criterios = datos.get("criterios")
    if not isinstance(criterios, list) or not criterios:
        raise ErrorSitio("comparativa.json: criterios debe ser una lista no vacia")
    for c in criterios:
        if not isinstance(c, str) or not IDENT.match(c):
            raise ErrorSitio("comparativa.json: id de criterio invalido: %r" % (c,))
    if len(set(criterios)) != len(criterios):
        raise ErrorSitio("comparativa.json: criterios repetidos")
    fuentes = datos.get("fuentes")
    if not isinstance(fuentes, dict) or not fuentes:
        raise ErrorSitio("comparativa.json: fuentes debe ser un objeto no vacio")
    for fid, f in fuentes.items():
        if not isinstance(f, dict):
            raise ErrorSitio("fuente %s: debe ser un objeto" % fid)
        url_https(f.get("url"), "fuente %s url" % fid)
        fecha_iso(f.get("consultado"), "fuente %s consultado" % fid)
    productos = datos.get("productos")
    if not isinstance(productos, list) or not productos:
        raise ErrorSitio("comparativa.json: productos debe ser una lista no vacia")
    ids = [p.get("id") if isinstance(p, dict) else None for p in productos]
    if len(set(ids)) != len(ids) or not all(isinstance(i, str) and IDENT.match(i) for i in ids):
        raise ErrorSitio("comparativa.json: ids de producto invalidos o repetidos")
    primero = textos[next(iter(textos))]
    notas = set(primero.get("notas") or {}) if isinstance(primero, dict) and isinstance(primero.get("notas"), dict) else set()
    for p in productos:
        pid = p["id"]
        cadena(p.get("nombre"), "producto %s nombre" % pid)
        url_https(p.get("web"), "producto %s web" % pid)
        if "repo" in p:
            url_https(p["repo"], "producto %s repo" % pid)
        valores = p.get("valores")
        if not isinstance(valores, dict) or sorted(valores) != sorted(criterios):
            raise ErrorSitio("producto %s: valores debe traer exactamente todos los criterios" % pid)
        for c, cel in valores.items():
            donde = "%s.%s" % (pid, c)
            if not isinstance(cel, dict) or cel.get("v") not in VALORES:
                raise ErrorSitio("%s: v debe ser uno de %s" % (donde, ", ".join(VALORES)))
            citadas = cel.get("fuentes", [])
            if not isinstance(citadas, list):
                raise ErrorSitio("%s: fuentes debe ser una lista" % donde)
            if cel["v"] != "desconocido" and not citadas:
                raise ErrorSitio("%s: toda celda distinta de desconocido necesita fuente" % donde)
            for f in citadas:
                if f not in fuentes:
                    raise ErrorSitio("%s: cita la fuente inexistente %r" % (donde, f))
            if "literal" in cel:
                cadena(cel["literal"], donde + " literal")
            if cel["v"] == "texto" and "literal" not in cel and donde not in notas:
                raise ErrorSitio("%s: v=texto exige literal o nota traducida" % donde)
            if "estado" in cel and cel["estado"] != "en_desarrollo":
                raise ErrorSitio("%s: estado solo admite en_desarrollo" % donde)
    pares = {"%s.%s" % (p["id"], c) for p in productos for c in criterios}
    idiomas = list(textos)
    base = textos[idiomas[0]]
    for i, t in textos.items():
        if not isinstance(t, dict):
            raise ErrorSitio("comparativa.%s.json: debe ser un objeto" % i)
        for k in SECCIONES_TEXTO:
            if k not in t:
                raise ErrorSitio("comparativa.%s.json: falta %r" % (i, k))
        hojas_json(t, "comparativa.%s.json" % i)
        for c in criterios:
            for k in ("nombre", "ayuda"):
                cadena(t["criterios"].get(c, {}).get(k), "comparativa.%s.json criterios.%s.%s" % (i, c, k))
        for p in productos:
            cadena(t["productos"].get(p["id"], {}).get("resumen"), "comparativa.%s.json productos.%s.resumen" % (i, p["id"]))
        for k in t["notas"]:
            if k not in pares:
                raise ErrorSitio("comparativa.%s.json: la nota %r no corresponde a ninguna celda" % (i, k))
        if not isinstance(t["meses"], list) or len(t["meses"]) != 12:
            raise ErrorSitio("comparativa.%s.json: meses debe tener 12 elementos" % i)
        if not all(m in t["formato_fecha"] for m in ("{d}", "{mes}", "{y}")):
            raise ErrorSitio("comparativa.%s.json: formato_fecha necesita {d}, {mes} y {y}" % i)
        for k in ("metodologia", "fortalezas", "limitaciones"):
            if not isinstance(t[k], list) or not t[k]:
                raise ErrorSitio("comparativa.%s.json: %s debe ser una lista no vacia" % (i, k))
        if rutas_json(t) != rutas_json(base):
            dif = sorted(rutas_json(t) ^ rutas_json(base))[:5]
            raise ErrorSitio("comparativa.%s.json y comparativa.%s.json difieren en: %s" % (i, idiomas[0], ", ".join(dif)))


def version_paquete():
    fuente = (REPO / "src" / "dixi_tower" / "__init__.py").read_text(encoding="utf-8")
    m = re.search(r'__version__\s*=\s*"([^"]+)"', fuente)
    if not m:
        raise ErrorSitio("no se encontro __version__ en src/dixi_tower/__init__.py")
    return m.group(1)


VERSION_OK = re.compile(r"^\d+\.\d+\.\d+$")
SIN_APPS = "ninguna"


def version_apps_valida(valor):
    """Version de la release con las apps de escritorio, o SIN_APPS para no ofrecerlas."""
    if valor != SIN_APPS and not VERSION_OK.match(valor or ""):
        raise ErrorSitio("--version-apps debe ser X.Y.Z o %r: %r" % (SIN_APPS, valor))
    return valor


class Sitio:
    def __init__(self, base_url=None, version_apps=None, version_windows=None):
        self.cfg = leer_json(SITIO / "sitio.json")
        self.base = (base_url or self.cfg["base_url"]).rstrip("/")
        self.idiomas = self.cfg["idiomas"]
        self.defecto = self.cfg["idioma_por_defecto"]
        self.cat = {i: aplanar(leer_json(SITIO / "locales" / ("%s.json" % i))) for i in self.idiomas}
        self.version = version_paquete()
        # Las descargas apuntan a una release publicada (sitio.yml pasa la ultima); sin
        # argumento, la del paquete.
        self.version_apps = version_apps_valida(version_apps or self.version)
        # El instalador de Windows llegó despues que las demas apps: va con su propia version
        # (la ultima release que lo tenga); sin argumento, la de las apps o la del paquete.
        self.version_windows = version_apps_valida(version_windows or version_apps or self.version)
        self.css = minificar_css((SITIO / "assets" / "sitio.css").read_text(encoding="utf-8"))
        self.salida = {}  # ruta relativa -> bytes
        self.comp = None
        self.comp_txt = {}
        ruta_comp = SITIO / "data" / "comparativa.json"
        if ruta_comp.exists():
            self.comp = leer_json(ruta_comp)
            self.comp_txt = {i: leer_json(SITIO / "locales" / ("comparativa.%s.json" % i)) for i in self.idiomas}
            validar_comparativa(self.comp, self.comp_txt)
        self.paginas = [p for p in self.cfg["paginas"] if p["id"] != "comparativa" or self.comp]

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
            return escapar(ctx[clave]) if tipo == "v" else ctx[clave]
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

    def json_ld_comparativa(self, idioma, url, titulo, descripcion):
        inicio = self.url("/%s/" % idioma)
        datos = {
            "@context": "https://schema.org",
            "@graph": [
                {"@type": "WebPage", "name": titulo, "description": descripcion, "url": url,
                 "inLanguage": idioma, "dateModified": self.comp["verificado"],
                 "isPartOf": {"@type": "WebSite", "name": self.cfg["nombre"], "url": inicio}},
                {"@type": "BreadcrumbList", "itemListElement": [
                    {"@type": "ListItem", "position": 1, "name": self.cfg["nombre"], "item": inicio},
                    {"@type": "ListItem", "position": 2,
                     "name": sin_marcas(self.cat[idioma]["nav.comparativa"]), "item": url}]},
            ],
        }
        cuerpo = json.dumps(datos, ensure_ascii=False, sort_keys=True, indent=2).replace("</", "<\\/")
        return '<script type="application/ld+json">\n%s\n</script>' % cuerpo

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

    # ---- comparativa ------------------------------------------------------
    def fecha_larga(self, idioma, iso):
        t = self.comp_txt[idioma]
        d = datetime.date.fromisoformat(iso)
        dia = "%02d" % d.day if t["meses"][0].isdigit() else str(d.day)
        return t["formato_fecha"].replace("{d}", dia).replace(
            "{mes}", t["meses"][d.month - 1]).replace("{y}", str(d.year))

    def bloque(self, parcial, idioma, ctx):
        return self.render("parciales/" + parcial, idioma, ctx).strip()

    def ctx_comparativa(self, idioma):
        datos, tx = self.comp, self.comp_txt[idioma]
        criterios = datos["criterios"]
        filas, productos = [], []
        for p in datos["productos"]:
            celdas = []
            for c in criterios:
                cel = p["valores"][c]
                clave = "%s.%s" % (p["id"], c)
                v = cel["v"]
                icono = "" if v == "texto" else '<span aria-hidden="true">%s</span> ' % ICONOS[v]
                texto = cel["literal"] if v == "texto" and "literal" in cel else (
                    "" if v == "texto" else self.t(idioma, CLAVE_VALOR[v]))
                insignia = ""
                if cel.get("estado") == "en_desarrollo":
                    insignia = ' <span class="insignia">%s</span>' % self.t(idioma, "comparativa.en_desarrollo")
                # La nota va plegada en su propia celda (<details>), sin lista aparte.
                ref = self.bloque("comparativa-nota.html", idioma, {"texto": tx["notas"][clave]}) \
                    if clave in tx["notas"] else ""
                celdas.append(self.bloque("comparativa-celda.html", idioma, {
                    "valor": v, "texto": texto,
                    "estado": ' data-estado="en_desarrollo"' if insignia else "",
                    "icono": icono, "insignia": insignia, "nota": ref}))
            filas.append(self.bloque("comparativa-fila.html", idioma, {
                "id": p["id"], "nombre": p["nombre"], "celdas": "".join(celdas)}))
            repo = self.bloque("comparativa-repo.html", idioma, {"repo": p["repo"]}) if "repo" in p else ""
            productos.append(self.bloque("comparativa-producto.html", idioma, {
                "nombre": p["nombre"], "resumen": tx["productos"][p["id"]]["resumen"],
                "web": p["web"], "repo": repo}))
        usadas = {}  # fuente -> producto -> nombres de los criterios que respalda
        for p in datos["productos"]:
            for c in criterios:
                for f in p["valores"][c].get("fuentes", []):
                    usadas.setdefault(f, {}).setdefault(p["nombre"], []).append(tx["criterios"][c]["nombre"])
        fuentes = [self.bloque("comparativa-fuente.html", idioma, {
            "url": f["url"], "productos": "; ".join(
                "%s (%s)" % (n, ", ".join(cs)) for n, cs in usadas.get(fid, {}).items()),
            "consultado": f["consultado"], "fecha": self.fecha_larga(idioma, f["consultado"])})
            for fid, f in datos["fuentes"].items()]

        def lista(items):
            return "".join(self.bloque("comparativa-li.html", idioma, {"texto": x}) for x in items)

        def definiciones(pares):
            return "".join(self.bloque("comparativa-dl.html", idioma, {"termino": a, "texto": b}) for a, b in pares)
        return {
            "verificado": datos["verificado"], "fecha": self.fecha_larga(idioma, datos["verificado"]),
            "aviso": tx["aviso"],
            "columnas": "".join(self.bloque("comparativa-columna.html", idioma, {
                "id": c, "nombre": tx["criterios"][c]["nombre"]}) for c in criterios),
            "filas": "".join(filas),
            "criterios": definiciones((tx["criterios"][c]["nombre"], tx["criterios"][c]["ayuda"]) for c in criterios),
            "productos": "".join(productos),
            "fortalezas": lista(tx["fortalezas"]), "limitaciones": lista(tx["limitaciones"]),
            "para_quien": definiciones((v["opcion"], v["texto"]) for v in tx["para_quien"].values()),
            "metodologia": lista(tx["metodologia"]), "fuentes": "".join(fuentes),
            "correcciones": tx["correcciones"], "url_correccion": self.cfg["urls"]["correccion"],
        }

    def enlaces_comparativa(self, idioma, pagina):
        if not self.comp:
            return {"nav_comparativa": "", "enlace_comparativa": "", "ruta_comparativa": ""}
        ruta = next(p for p in self.paginas if p["id"] == "comparativa")["ruta"][idioma]
        actual = ' aria-current="page"' if pagina["id"] == "comparativa" else ""
        return {
            "ruta_comparativa": ruta,
            "nav_comparativa": self.bloque("nav-comparativa.html", idioma, {"ruta_comparativa": ruta, "actual": actual}),
            "enlace_comparativa": self.bloque("enlace-comparativa.html", idioma, {"ruta_comparativa": ruta}),
        }

    def alternos(self, url_de):
        return "\n".join(self.render("parciales/alterno.html", self.defecto, {"idioma": i, "url": url_de(i)}).strip()
                         for i in self.idiomas)

    def items_selector(self, idioma, ruta_de, activo):
        return "\n".join(self.render("parciales/selector-item.html", idioma, {
            "ruta": ruta_de(i), "idioma": i, "nombre": self.t(i, self.cfg["idioma_nombre"][i]),
            "actual": ' aria-current="page"' if i == activo else ""}).strip() for i in self.idiomas)

    def selector(self, idioma, ruta_de):
        return self.render("parciales/selector.html", idioma, {
            "nombre": self.t(idioma, self.cfg["idioma_nombre"][idioma]), "codigo": idioma.upper(),
            "items": self.items_selector(idioma, ruta_de, idioma)}).strip()

    # ---- paginas ----------------------------------------------------------
    def pagina_idioma(self, pagina, idioma):
        og = self.cfg["og_locale"]
        social = self.cfg["imagen_social"]
        imagen = self.url("/" + social["archivo"])
        url = self.url(pagina["ruta"][idioma])
        titulo = sin_marcas(self.cat[idioma][pagina["titulo"]])
        descripcion = sin_marcas(self.cat[idioma][pagina["descripcion"]])
        x_default = self.url("/") if pagina["id"] == "inicio" else self.url(pagina["ruta"][self.defecto])
        jsonld = self.json_ld_comparativa(idioma, url, titulo, descripcion) \
            if pagina["id"] == "comparativa" else self.json_ld(idioma, url, imagen)
        head = self.render("parciales/head-seo.html", idioma, {
            "descripcion": descripcion, "url": url,
            "alternos": self.alternos(lambda i: self.url(pagina["ruta"][i])),
            "url_defecto": x_default, "titulo": titulo, "imagen": imagen,
            "imagen_ancho": str(social["ancho"]), "imagen_alto": str(social["alto"]),
            "og_locale": og[idioma],
            "og_alternos": "\n".join(self.render("parciales/og-alterno.html", idioma, {"locale": og[i]}).strip()
                                     for i in self.idiomas if i != idioma),
            "jsonld": jsonld}).rstrip()
        ctx = {
            "version": self.version, "url_repo": self.cfg["urls"]["repo"],
            "url_pypi": self.cfg["urls"]["pypi"], "ruta_inicio": "/%s/" % idioma,
            "ancla": "" if pagina["id"] == "inicio" else "/%s/" % idioma,
            **self.rutas_repo(idioma)}
        ctx.update(self.enlaces_comparativa(idioma, pagina))
        captura = self.cfg["captura"][idioma]
        ctx["marca"] = self.plantilla("parciales/marca.html").strip()
        ctx["cabecera"] = self.render("parciales/cabecera.html", idioma, {
            **ctx, "selector": self.selector(idioma, lambda i: pagina["ruta"][i])}).rstrip()
        ctx["pie"] = self.render("parciales/pie.html", idioma, ctx).rstrip()
        ctx["captura"] = self.render("parciales/captura.html", idioma, {
            "webp": "/%s.webp" % captura["archivo"], "jpg": "/%s.jpg" % captura["archivo"],
            "ancho": str(captura["ancho"]), "alto": str(captura["alto"])}).rstrip()
        ctx["tarjetas"] = self.tarjetas(idioma)
        ctx["bloque_apps"] = self.bloque_apps(idioma)
        sin_publicar = any(f["estado"] == "sin_publicar"
                           for f in leer_json(SITIO / "data" / "funciones.json")["funciones"])
        ctx["bloque_desarrollo"] = self.render("parciales/desarrollo.html", idioma, {}).rstrip() \
            if sin_publicar else ""
        if pagina["id"] == "comparativa":
            ctx.update(self.ctx_comparativa(idioma))
        cuerpo = self.render(pagina["plantilla"], idioma, ctx).rstrip()
        self.salida[pagina["salida"][idioma]] = self.documento(idioma, titulo, head, cuerpo).encode("utf-8")

    def bloque_apps(self, idioma):
        v, w = self.version_apps, self.version_windows
        repo = self.cfg["urls"]["repo"]
        windows = {"windows_li": "", "windows_nota": ""}
        if w != SIN_APPS:
            exe = "%s/releases/download/v%s/DixiTower-%s-setup.exe" % (repo, w, w)
            windows = {k: self.render("parciales/app-windows-%s.html" % k.split("_")[1], idioma,
                                      {"url_exe": exe}).rstrip() for k in windows}
        if v == SIN_APPS:
            if w == SIN_APPS:
                return ""
            return self.render("parciales/app-windows.html", idioma, windows).rstrip()
        base = "%s/releases/download/v%s/" % (repo, v)
        return self.render("parciales/apps-escritorio.html", idioma, dict(windows, **{
            "version_apps": v,
            "url_dmg": base + "DixiTower-%s.dmg" % v,
            "url_deb": base + "dixi-tower-app_%s_all.deb" % v,
            "url_appimage": base + "DixiTower-%s-x86_64.AppImage" % v,
            "url_release": "%s/releases/tag/v%s" % (repo, v)})).rstrip()

    def pagina_raiz(self):
        cfg = self.cfg["pagina_raiz"]
        js = self.plantilla(cfg["script"]).replace("__IDIOMAS__", json.dumps(self.idiomas)) \
            .replace("__DEFECTO__", self.defecto)
        script = "\n%s" % js
        head = self.render("parciales/head-raiz.html", self.defecto, {
            "alternos": self.alternos(lambda i: self.url("/%s/" % i)), "url_defecto": self.url("/"),
            "ruta_defecto": "/%s/" % self.defecto, "script": "<script>%s</script>" % script}).rstrip()
        cuerpo = self.render(cfg["plantilla"], self.defecto, {
            "marca": self.plantilla("parciales/marca.html").strip(),
            "enlaces": self.items_selector(self.defecto, lambda i: "/%s/" % i, None)}).rstrip()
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
        for pagina in self.paginas:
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
        for pagina in self.paginas:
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
    ap.add_argument("--version-apps", default=None,
                    help="version de la release con las apps (X.Y.Z) o %r; por defecto, la del paquete" % SIN_APPS)
    ap.add_argument("--version-windows", default=None,
                    help="version de la release con el instalador de Windows (X.Y.Z) o %r; por defecto, la de las apps" % SIN_APPS)
    args = ap.parse_args(argv)
    try:
        sitio = Sitio(args.base_url, args.version_apps, args.version_windows)
        sitio.construir()
        sitio.escribir(args.out)
    except (ErrorSitio, OSError, KeyError, ValueError, TypeError, AttributeError) as e:
        print("build.py: %s: %s" % (type(e).__name__, e), file=sys.stderr)
        return 1
    print("sitio construido en %s (%d archivos)" % (args.out, len(sitio.salida)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
