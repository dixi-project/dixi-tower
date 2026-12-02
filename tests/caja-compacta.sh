#!/usr/bin/env bash
# Caja del agente más compacta: ayuda plegable, sin botones 1/2/3 y «Detener agente» junto a
# las teclas.
#
# Contrato que fijan estas pruebas:
#   ayuda     los textos `teclado` y `adjuntos_ayuda` (siguen siendo <p class="ayuda discreta">)
#             van dentro de <details id="caja-ayuda"> (cerrado por defecto) con un <summary> que
#             dice caja_ayuda (5 idiomas); #ayuda-adjunto y #ayuda-dictado quedan fuera, a la
#             vista. Abierto o cerrado se recuerda en localStorage 'torre.caja.ayuda'
#   teclas    ya no hay botones data-tecla 1, 2 ni 3; siguen Enter, Escape, Tab, Up y Down. Las
#             teclas 1, 2 y 3 del teclado siguen aceptadas (panel.TECLAS)
#   detener   el botón [data-detener] va justo después de las teclas y no se empuja a la
#             derecha: `#consola [data-detener]` con margin-left:0
#
#   tests/caja-compacta.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-caja.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-caja-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"

python3 -B - <<'PY'
import html, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
css = re.sub(r"\s+", " ", panel.CSS)
def regla(sel):
    m = re.search(r"(?:^|[}\s])" + re.escape(sel) + r"\s*\{([^}]*)\}", css)
    return m.group(1).replace(" ", "") if m else ""
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i); t = panel.CAT[i]
    c = h[h.index('<form id="consola">'):]; c = c[:c.index("</form>")]
    m = re.search(r'<details id="caja-ayuda"[^>]*>(.*?)</details>', c, re.S)
    det = m.group(0) if m else ""
    ok = bool(m) and " open" not in det[:det.index(">")] and t.get("caja_ayuda") \
        and re.search(r"<summary[^>]*>" + re.escape(html.escape(t.get("caja_ayuda", "-"))) + "</summary>", det) \
        and all(html.escape(t[k]) in det for k in ("teclado", "adjuntos_ayuda")) \
        and 'id="ayuda-adjunto"' not in det and 'id="ayuda-dictado"' not in det \
        and 'id="ayuda-adjunto"' in c and 'id="ayuda-dictado"' in c
    debe(f"/{i}/ ayuda dentro de <details id=\"caja-ayuda\"> cerrado, con su resumen; avisos fuera", bool(ok))
    teclas = re.findall(r'data-tecla="([^"]+)"', c)
    debe(f"/{i}/ sin botones 1, 2 y 3; con Enter, Esc, Tab, ↑ y ↓", teclas == ["Enter", "Escape", "Tab", "Up", "Down"] or print("         |", teclas))
    debe(f"/{i}/ «Detener agente» justo después de las teclas", re.search(r'data-tecla="Down"[^>]*>[^<]*</button></span>\s*<button[^>]*data-detener', c) is not None)
debe("las teclas 1, 2 y 3 del teclado siguen aceptadas", {"1", "2", "3"} <= panel.TECLAS)
debe("«Detener agente» no se empuja a la derecha", "margin-left:0" in regla("#consola [data-detener]"))
js = panel.JS.replace(" ", "")
debe("se recuerda si la ayuda está abierta", "localStorage.getItem('torre.caja.ayuda')" in js and "localStorage.setItem('torre.caja.ayuda'" in js
     and "$('caja-ayuda').addEventListener('toggle'" in js)
print("\nTodo pasó." if not f else "\nHubo fallos.")
sys.exit(1 if f else 0)
PY
