#!/usr/bin/env bash
# Configuración de la torre y Ajustes del agente más compactos: más anchos y con las ayudas
# plegadas tras «Ver detalle».
#
# Contrato que fijan estas pruebas:
#   ancho     #ajustes mide min(720px,94vw); los demás diálogos siguen con el ancho general
#   pestañas  `dialog .pestanas` en fila: la regla en columna de las pestañas Terminal/Archivos
#             no debe apilar Agentes/Proyectos/Tareas
#   ayudas    los textos de ayuda fijos del formulario (autonomia_ayuda, mic_ayuda, voz_ayuda,
#             relevo_ayuda, historial_ayuda, limites_ayuda, codex_nota, auto_ayuda,
#             carpeta_ayuda, tope_revision_ayuda, cola_ayuda, tablero_ayuda) son <p class="… aj-det">;
#             se ocultan con `#ajustes:not(.detalle) .aj-det{display:none}` y, a la vista, van a
#             11.5px. Los avisos dinámicos (#aj-c-sugerida, #aj-c-aviso, #aj-error) no se pliegan
#   botón     #aj-ver-detalle (type=button, aria-expanded="false", aria-controls="form-ajustes")
#             con data-ver y data-ocultar (claves ajustes_ver_detalle y ajustes_ocultar_detalle en
#             los 5 idiomas); alterna la clase `detalle` en #ajustes y se recuerda en
#             localStorage 'torre.ajustes.detalle'
#
#   tests/ajustes-compactos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-ajustes-compactos.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-ajc-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"

python3 -B - <<'PY'
import html, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

IDIOMAS = ("es", "en", "pt", "fr", "de")
AYUDAS = ("autonomia_ayuda", "mic_ayuda", "voz_ayuda", "relevo_ayuda", "historial_ayuda", "limites_ayuda",
          "codex_nota", "auto_ayuda", "carpeta_ayuda", "tope_revision_ayuda", "cola_ayuda", "tablero_ayuda")
css = re.sub(r"\s+", " ", panel.CSS)
js = panel.JS

def regla(selector):
    m = re.search(r"(?:^|[}\s])" + re.escape(selector) + r"\s*\{([^}]*)\}", css)
    return m.group(1).replace(" ", "") if m else None

print("1. Ancho")
r = regla("#ajustes")
debe("#ajustes mide min(720px,94vw)", r is not None and "width:min(720px,94vw)" in r)
debe("los demás diálogos siguen con el ancho general", "width:min(580px,92vw)" in (regla("dialog") or ""))

debe("las pestañas del diálogo van en fila (la columna de .pestanas es de Terminal/Archivos)",
     "flex-direction:row" in (regla("dialog .pestanas") or ""))

print("2. Ayudas plegadas")
for i in IDIOMAS:
    h = panel.pagina(i)
    ini = h.index('<dialog id="ajustes"'); dlg = h[ini:h.index("</dialog>", ini)]
    malas = []
    for k in AYUDAS:
        texto = html.escape(panel.CAT[i][k])
        m = re.search(r'<p([^>]*)>' + re.escape(texto) + r'</p>', dlg)
        cls = re.search(r'class="([^"]*)"', m.group(1)).group(1).split() if m and 'class="' in m.group(1) else []
        if "aj-det" not in cls:
            malas.append(k)
    debe(f"/{i}/ las 12 ayudas fijas llevan aj-det", not malas or print("         | sin aj-det:", malas))
    dinamicos = [re.search(r'<p[^>]*id="%s"[^>]*>' % x, dlg) for x in ("aj-c-sugerida", "aj-c-aviso", "aj-error")]
    debe(f"/{i}/ los avisos dinámicos no se pliegan", all(d and "aj-det" not in d.group(0) for d in dinamicos))
    b = re.search(r'<button[^>]*id="aj-ver-detalle"[^>]*>', dlg)
    t = panel.CAT[i]
    ok = bool(b) and 'type="button"' in b.group(0) and 'aria-expanded="false"' in b.group(0) \
        and 'aria-controls="form-ajustes"' in b.group(0) \
        and t.get("ajustes_ver_detalle") and t.get("ajustes_ocultar_detalle") \
        and f'data-ver="{html.escape(t.get("ajustes_ver_detalle", "-"), quote=True)}"' in b.group(0) \
        and f'data-ocultar="{html.escape(t.get("ajustes_ocultar_detalle", "-"), quote=True)}"' in b.group(0)
    debe(f"/{i}/ botón «Ver detalle» con sus textos", ok)
debe("CSS oculta las ayudas sin .detalle", "display:none" in (regla("#ajustes:not(.detalle) .aj-det") or ""))
debe("a la vista, las ayudas van a 11.5px", "font-size:11.5px" in (regla(".aj-det") or regla("#ajustes .aj-det") or ""))

print("3. Botón")
debe("alterna la clase detalle en #ajustes", "classList.toggle('detalle'" in js)
debe("actualiza aria-expanded", "aj-ver-detalle" in js and "aria-expanded" in js)
debe("se recuerda en este navegador", "localStorage.getItem('torre.ajustes.detalle')" in js
     and "localStorage.setItem('torre.ajustes.detalle'" in js)

print()
print("Todo pasó." if not fallos else "Hubo fallos.")
sys.exit(1 if fallos else 0)
PY
