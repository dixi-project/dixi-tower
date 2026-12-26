#!/usr/bin/env bash
# Celular, quinta parte (1e de docs/movil.md): el manual y la guía de uso explican cómo usar
# Dixi Tower desde el celular, en español y en inglés.
#
# Contrato que fijan estas pruebas:
#   manual   docs/manual.es.md y docs/manual.md tienen la sección 12 («Usar Dixi Tower desde el
#            celular» / «Use Dixi Tower from your phone»), enlazada en el índice; «Problemas
#            frecuentes» / «Troubleshooting» pasa a ser la 13 y su enlace del índice funciona.
#            La sección dice: Tailscale y `tailscale serve --bg 4311`, guardar la dirección, ligar
#            con el QR de Ajustes › Celular (5 minutos, un solo uso), instalarla en la pantalla de
#            inicio, activar avisos (en iPhone, desde la app instalada), qué NO se puede hacer
#            desde el celular (integrar un PR, Shell, editar archivos) y cómo quitar un celular.
#   guía     docs/uso.md y docs/usage.md tienen la sección «Celular» / «Phone» con todos los
#            subcomandos y las variables DIXI_TOWER_MOBILE, _PORT y _HOSTS, y dicen que la puerta
#            móvil escucha en 127.0.0.1:4311 y que el aviso va vacío.
#   fallos   la tabla de problemas de ambos manuales trae al menos una fila sobre el celular.
#   plan     docs/movil.md enlaza el manual.
#
#   tests/celular-docs.sh
set -uo pipefail
cd "$(dirname "$0")/.."
python3 -B - <<'PY'
import re, sys
f = 0
def debe(nombre, ok):
    global f
    print(("  ok   " if ok else "  FAIL ") + nombre)
    if not ok: f += 1
def leer(r):
    with open(r, encoding="utf-8") as a: return a.read()
def seccion(texto, titulo, nivel="## "):
    """El cuerpo de la sección cuyo encabezado empieza por `titulo`, hasta el siguiente del mismo nivel."""
    m = re.search(r"^%s%s[^\n]*\n" % (re.escape(nivel), re.escape(titulo)), texto, re.M)
    if not m: return ""
    resto = texto[m.end():]
    n = re.search(r"^%s" % re.escape(nivel), resto, re.M)
    return resto[:n.start()] if n else resto
def ancla(titulo):
    t = titulo.strip().lower()
    t = re.sub(r"[^\w\s-]", "", t, flags=re.U)
    return re.sub(r"\s+", "-", t)

MANUALES = {
    "es": dict(ruta="docs/manual.es.md", sec="12. Usar Dixi Tower desde el celular", fallos="13. Problemas frecuentes",
               ajustes="Ajustes › Celular", ligar="dixi-tower celular ligar", direccion="dixi-tower celular direccion",
               red="dixi-tower celular red", quitar="dixi-tower celular quitar", avisos="Activar avisos",
               inicio="pantalla de inicio", minutos="5 minutos", un_uso="un solo uso",
               no=("integrar", "Shell", "editar archivos"), encendido="encendido", vacio="vacío",
               fila=r"(?i)celular"),
    "en": dict(ruta="docs/manual.md", sec="12. Use Dixi Tower from your phone", fallos="13. Troubleshooting",
               ajustes="Settings › Phone", ligar="dixi-tower phone pair", direccion="dixi-tower phone address",
               red="dixi-tower phone network", quitar="dixi-tower phone remove", avisos="Turn on notifications",
               inicio="Home Screen", minutos="5 minutes", un_uso="single use",
               no=("merge", "Shell", "edit files"), encendido="turned on", vacio="empty",
               fila=r"(?i)phone"),
}
for i, m in MANUALES.items():
    t = leer(m["ruta"])
    s = seccion(t, m["sec"])
    debe("manual %s: existe la sección «%s»" % (i, m["sec"]), bool(s))
    debe("manual %s: el índice enlaza la sección 12" % i, "](#%s)" % ancla(m["sec"]) in t)
    debe("manual %s: «%s» es la sección 13" % (i, m["fallos"]), bool(seccion(t, m["fallos"])))
    debe("manual %s: el índice enlaza la sección 13" % i, "](#%s)" % ancla(m["fallos"]) in t)
    debe("manual %s: ya no queda una sección 12 de problemas" % i, not re.search(r"^## 12\. (Problemas|Troubleshooting)", t, re.M))
    debe("manual %s: ningún enlace apunta al ancla vieja de la 12" % i, "#12-problemas-frecuentes" not in t and "#12-troubleshooting" not in t)
    debe("manual %s: nombra Tailscale" % i, "Tailscale" in s)
    debe("manual %s: da el comando tailscale serve --bg 4311" % i, "tailscale serve --bg 4311" in s)
    debe("manual %s: dice cómo guardar la dirección" % i, m["direccion"] in s)
    debe("manual %s: nombra «dixi-tower … red» para saber qué falta" % i, m["red"] in s)
    debe("manual %s: liga desde %s" % (i, m["ajustes"]), m["ajustes"] in s and "QR" in s)
    debe("manual %s: liga también desde la terminal" % i, m["ligar"] in s)
    debe("manual %s: el código vale 5 minutos y un solo uso" % i, m["minutos"] in s and m["un_uso"] in s)
    debe("manual %s: explica añadirla a la pantalla de inicio" % i, m["inicio"] in s)
    debe("manual %s: explica «%s»" % (i, m["avisos"]), m["avisos"] in s and "iPhone" in s)
    debe("manual %s: dice que el aviso va vacío" % i, m["vacio"] in s)
    debe("manual %s: dice que el ordenador tiene que estar encendido" % i, m["encendido"] in s)
    for palabra in m["no"]:
        debe("manual %s: dice que desde el celular no se puede: %s" % (i, palabra), palabra in s)
    debe("manual %s: dice cómo quitar un celular" % i, m["quitar"] in s)
    debe("manual %s: la tabla de problemas trae una fila del celular" % i,
         any(re.search(m["fila"], linea) for linea in seccion(t, m["fallos"]).splitlines() if linea.startswith("|")))

GUIAS = {
    "es": dict(ruta="docs/uso.md", sec="Celular", orden="dixi-tower celular",
               subs=("ligar", "lista", "quitar", "direccion", "red", "avisos"), vacio="vacío"),
    "en": dict(ruta="docs/usage.md", sec="Phone", orden="dixi-tower phone",
               subs=("pair", "list", "remove", "address", "network", "notifications"), vacio="empty"),
}
for i, g in GUIAS.items():
    t = leer(g["ruta"])
    s = seccion(t, g["sec"])
    debe("guía %s: existe la sección «%s»" % (i, g["sec"]), bool(s))
    for sub in g["subs"]:
        debe("guía %s: documenta «%s %s»" % (i, g["orden"], sub), "%s %s" % (g["orden"], sub) in s)
    debe("guía %s: dice que la puerta móvil escucha en 127.0.0.1:4311" % i, "127.0.0.1:4311" in s)
    debe("guía %s: dice que el aviso va vacío" % i, g["vacio"] in s)
    debe("guía %s: nombra dispositivos.json y celular.log" % i, "dispositivos.json" in s and "celular.log" in s)
    for var in ("DIXI_TOWER_MOBILE", "DIXI_TOWER_MOBILE_PORT", "DIXI_TOWER_MOBILE_HOSTS"):
        debe("guía %s: la tabla de variables trae %s" % (i, var), re.search(r"^\| `%s` \|" % var, t, re.M) is not None)

plan = leer("docs/movil.md")
debe("el plan enlaza el manual", "manual.es.md" in plan)
print()
print("Todo pasó." if not f else "Hubo fallos: %d" % f)
sys.exit(1 if f else 0)
PY
