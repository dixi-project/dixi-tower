# Sitio público de Dixi Tower

## Propósito

Sitio estático, en cinco idiomas (español, inglés, portugués de Brasil, francés y alemán), de https://dixi-tower.dixi-project.com/. Lo genera `site/build.py` (solo biblioteca estándar de Python) y se publica en GitHub Pages al integrar en `main`.

## Estructura

```
site/
  build.py            generador
  sitio.json          URL base, idiomas, idioma por defecto, og:locale, páginas y enlaces del repo
  locales/{es,en,pt,fr,de}.json  catálogos de textos (mismas claves, redactados por idioma)
  data/funciones.json   tarjetas de funciones; estado "publicado" o "sin_publicar"
  data/comparativa.json hechos de la comparativa (productos, criterios, fuentes y fecha)
  locales/comparativa.{es,en,pt,fr,de}.json  textos de la comparativa (notas, resúmenes, posicionamiento)
  plantillas/         HTML con marcadores {{t:clave}}, {{v:variable}}, {{h:bloque}}
  assets/             CSS (se incrusta), imágenes, favicon e imagen social
  static/             plantilla de robots.txt
  _dist/              salida (ignorada por git)
```

Cada página de idioma tiene su URL (`/es/`, `/en/`, `/pt/`, `/fr/`, `/de/`), `hreflang` con `x-default`, `canonical` propio, Open Graph, JSON-LD y 0 JavaScript. La raíz `/` solo redirige: usa `navigator.languages` y, si ninguno es compatible, `/en/`. El CSS va incrustado y la CSP (en `<meta>`) lo permite por hash.

Las funciones que están en [`CHANGELOG.md`](../CHANGELOG.md) «Sin publicar» se marcan `sin_publicar` en `data/funciones.json` y llevan la insignia «En desarrollo». Al publicar una versión, pásalas a `publicado`.

## Actualizar la comparativa

La comparativa (`/es/comparativa/`, `/en/comparison/`, `/pt/comparativo/`, `/fr/comparatif/`, `/de/vergleich/`) existe mientras exista `data/comparativa.json`; sin ese archivo el sitio se construye sin ella (y sin sus enlaces).

- **Hechos** en `data/comparativa.json`: `verificado` (fecha ISO de la última revisión), `criterios`, `productos` (cada uno con todos los criterios en `valores`) y `fuentes` (`url` https y `consultado`, fecha ISO). Cada celda lleva `v` (`si`, `no`, `parcial`, `desconocido` o `texto`) y `fuentes` con ids de `fuentes`. Toda celda que no sea `desconocido` necesita al menos una fuente; lo que no se confirme en una fuente primaria queda `desconocido`, nunca se supone. `texto` exige `literal` (valor que no se traduce, como `MIT`) o una nota. `"estado": "en_desarrollo"` marca una función de Dixi Tower que aún no está en la última versión de PyPI y muestra la insignia; quítalo al publicarla.
- **Textos** en `locales/comparativa.{es,en,pt,fr,de}.json`, con las mismas claves y redactados por idioma (no traducciones literales): nombre y ayuda de cada criterio, resumen de cada producto, `notas` (clave `producto.criterio`; la celda enlaza a su nota), `metodologia`, `aviso`, `fortalezas`, `limitaciones` y `para_quien`. Sin comillas invertidas ni HTML. Mantén los matices: la barrera y los límites de Dixi Tower aplican de lleno con Claude Code; con Codex la barrera es su sandbox; con motores propios no aplican.
- **Fecha**: al revisar la comparativa, actualiza `verificado` y el `consultado` de cada fuente que vuelvas a leer. La página muestra `verificado` como «Última verificación» (el mes se escribe con los catálogos, sin depender del locale del sistema).
- Estrellas, precios y otras cifras que cambian a diario no se publican; si algún día se añaden, siempre con fecha.

El build **falla (código 1)** si el esquema no se cumple: fecha no ISO o futura (compara con la fecha de hoy solo para validar; no entra en la salida, así que sigue siendo reproducible), valor fuera de `si|no|parcial|desconocido|texto`, celda sin fuente o con una fuente inexistente, URL que no sea https, producto sin todos los criterios, o catálogos `es` y `en` con claves distintas o vacías. Las correcciones llegan por la plantilla de issue `.github/ISSUE_TEMPLATE/correccion-comparativa.yml`.

## Construir y probar

```sh
python3 site/build.py --out site/_dist
python3 -m unittest discover -s tests/sitio -v
```

`--base-url https://otro.dominio` cambia las URLs absolutas (y el `CNAME`). `--version-apps X.Y.Z` fija la release a la que apuntan las descargas de las apps de escritorio (por defecto, la versión del paquete; `ninguna` quita el bloque). En la CI, `sitio.yml` pasa la última release que tiene el `.dmg`, el `.deb` y la AppImage, y `release.yml` vuelve a publicar el sitio al adjuntarlos. Enlaces externos: `SITIO_ENLACES_EXTERNOS=1 python3 -m unittest discover -s tests/sitio -v`.

## Previsualizar

```sh
python3 -m http.server 8000 -d site/_dist
# http://localhost:8000/  ·  /es/  ·  /en/  ·  /es/comparativa/  ·  /en/comparison/
```

## Validar el HTML

La integración continua usa [Nu HTML Checker](https://validator.github.io/validator/) en Docker. Para repetirlo en local:

```sh
docker run --rm -v "$PWD/site/_dist:/dist:ro" ghcr.io/validator/validator:latest \
  vnu --Werror --also-check-css --filterpattern '.*Content Security Policy.*' \
  /dist/index.html /dist/404.html /dist/es/index.html /dist/en/index.html \
  /dist/es/comparativa/index.html /dist/en/comparison/index.html
```

El filtro quita los avisos informativos sobre la CSP: vnu no calcula los hashes de `style-src` y `script-src`. Esa parte la comprueban las pruebas de `tests/sitio`.

## Regenerar las imágenes

`assets/img/` guarda derivados de `docs/img/{es,en,pt,fr,de}-needs-you.jpg` (1512 px de ancho; las de pt/fr/de solo las usa el sitio, porque los manuales están en es/en) reducidos a 1200 px, en WebP y JPG:

```sh
for l in es en pt fr de; do
  cwebp -quiet -q 80 -resize 1200 0 docs/img/$l-needs-you.jpg -o site/assets/img/$l-needs-you-1200.webp
  sips -s format jpeg -s formatOptions 72 --resampleWidth 1200 docs/img/$l-needs-you.jpg --out site/assets/img/$l-needs-you-1200.jpg
done
```

(`cwebp` viene con `brew install webp`; `sips` es de macOS: en otro sistema, usa ImageMagick con `-resize 1200x -quality 72`.) Si cambia el tamaño, actualiza `ancho` y `alto` en `sitio.json`. `assets/favicon.svg` y `assets/social-preview.png` son copias de `docs/assets/`; la imagen social solo existe en inglés.

Las dos capturas (es y en) son anteriores al botón **Terminal**: conviene rehacerlas cuando se actualicen las capturas de los manuales.

## Desplegar (pasos humanos, una sola vez)

1. GitHub › `dixi-project/dixi-tower` › Settings › Pages › Source: **GitHub Actions**.
2. (Recomendado) Organización `dixi-project` › Settings › Pages › Verified domains: añade `dixi-project.com` y crea en Route 53 el TXT `_github-pages-challenge-dixi-project.dixi-project.com` que te indique GitHub.
3. Route 53, zona `dixi-project.com`: registro CNAME `dixi-tower` → `dixi-project.github.io`, TTL 300.
4. Settings › Pages › Custom domain: `dixi-tower.dixi-project.com`; espera a que pase el chequeo de DNS.
5. Integra el PR en `main` (o lanza `workflow_dispatch` de `sitio.yml` desde `main`). Cuando GitHub emita el certificado, marca **Enforce HTTPS**.
6. Comprueba: `curl -sI https://dixi-tower.dixi-project.com/es/` devuelve 200 por HTTPS y `/` redirige según el idioma. Mide con PageSpeed Insights en móvil (LCP < 2,5 s, CLS < 0,1, INP < 200 ms). En Google Search Console da de alta el dominio y envía `sitemap.xml`.
7. El environment `github-pages` queda limitado a `main` (valor predeterminado). El job de despliegue lleva además `if: github.ref == 'refs/heads/main'`.

`.github/workflows/sitio.yml` solo se ejecuta al empujar a `main` cambios en `site/**`, `src/dixi_tower/__init__.py` (la versión), `tests/sitio/**` o el propio workflow, y a mano con `workflow_dispatch`.

## Rollback

Revierte el merge en `main` y deja que el workflow republique. Para apagar el sitio: Settings › Pages › **Unpublish site** y borra el CNAME `dixi-tower` en Route 53.

## Excepciones a la política i18n

La política (`00-governance/policies/i18n-policy.md` de `sys_iadev`) pide `es` como idioma de respaldo y una redirección 302 de `/` según `Accept-Language`. Aquí:

- **Idioma de respaldo `en`**, no `es`: decisión del dueño, para que quien no hable ni español ni inglés caiga en la versión más difundida.
- **Redirección de `/` en el navegador**, no en el servidor: GitHub Pages sirve archivos estáticos y no permite responder con 302 según `Accept-Language`. La raíz usa un script de 11 líneas con `navigator.languages`, un `<noscript>` con `meta refresh` a `/en/` y dos enlaces visibles, y lleva `hreflang` completo con `x-default`, sin `canonical` a un idioma. No guarda nada en `localStorage` ni en cookies.

Esta política exige un ADR para cada excepción; ese ADR corresponde a `sys_iadev` y no se creó en este repositorio.

## Chequeo manual opcional: `/validatei18n`

El validador `/validatei18n` de `sys_iadev` se puede lanzar contra `site/` como chequeo manual. Espera falsos positivos: busca rutas y catálogos con su propia convención, y no reconoce las excepciones anteriores (respaldo `en`, redirección en navegador) mientras no haya un ADR. Las pruebas de `tests/sitio` son la comprobación que cuenta.
