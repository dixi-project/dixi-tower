#!/usr/bin/env bash
# Voz: botón de la barra lateral para activar o desactivar la escucha de «Dixi» sin entrar en
# Configuración.
#
# Contrato que fijan estas pruebas:
#   - la página tiene <button id="escucha" aria-pressed="false"> junto a «Configuración», con
#     title y aria-label, en los 5 idiomas (claves escucha_boton, escucha_on, escucha_off)
#   - al pulsarlo guarda 'torre.voz' y llama a activarEscucha() o desactivarEscucha()
#   - refleja el estado con aria-pressed y su título (función escuchaBoton) al cargar, al
#     pulsarlo y al cambiar la casilla «Escuchar «Dixi»» de Configuración
#   - la casilla de Configuración sigue al botón
#   - simulado en Node: pulsar dos veces activa y desactiva, y la casilla queda igual
#
#   tests/boton-escucha.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-boton-esc.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-boton-esc-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"

python3 -B - <<'PY'
import os, re, subprocess, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1

for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    m = re.search(r'<button[^>]*id="escucha"[^>]*>', h)
    b = m.group(0) if m else ""
    debe(f"botón de escucha en la página ({i})", bool(b) and 'aria-pressed="false"' in b and "title=" in b and "aria-label=" in b)
    debe(f"junto a Configuración ({i})", bool(m) and abs(m.start() - h.find('id="abrir-config"')) < 600)
    debe(f"claves escucha_* ({i})", all(panel.CAT[i].get(k) for k in ("escucha_boton", "escucha_on", "escucha_off")))

js = panel.JS.replace(" ", "")
m = re.search(r"\$\('escucha'\)\.addEventListener\('click',function\(\)\{(.*?)\}\);", js, re.S)
c = m.group(1) if m else ""
debe("al pulsarlo guarda torre.voz", "localStorage.setItem('torre.voz'" in c)
debe("y activa o desactiva la escucha", "activarEscucha()" in c and "desactivarEscucha()" in c)
debe("y refleja el estado", "escuchaBoton()" in c)
m = re.search(r"\$\('aj-voz'\)\.addEventListener\('change',function\(\)\{(.*?)\}\);", js, re.S)
debe("la casilla de Configuración actualiza el botón", bool(m) and "escuchaBoton()" in m.group(1))
debe("el botón se pinta al cargar", re.search(r"(^|[;}\n])escuchaBoton\(\);", js) is not None)

# Simulación en Node: el handler de clic y escuchaBoton con un DOM mínimo.
def cuerpo(nombre):
    i = panel.JS.find("function " + nombre + "(")
    if i < 0: return ""
    n, j = 0, panel.JS.find("{", i)
    for k in range(j, len(panel.JS)):
        n += {"{": 1, "}": -1}.get(panel.JS[k], 0)
        if n == 0: return panel.JS[i:k + 1]
    return ""
i = panel.JS.find("$('escucha').addEventListener('click'")
clic = ""
if i >= 0:
    n, j = 0, panel.JS.find("{", i)
    for k in range(j, len(panel.JS)):
        n += {"{": 1, "}": -1}.get(panel.JS[k], 0)
        if n == 0: clic = panel.JS[i:panel.JS.find(";", k) + 1]; break
node = r"""
var ls={};var localStorage={getItem:function(k){return k in ls?ls[k]:null;},setItem:function(k,v){ls[k]=String(v);},removeItem:function(k){delete ls[k];}};
function el(){var a={};return {checked:false,dataset:{on:'on',off:'off',titulo:'Escuchar'},setAttribute:function(k,v){a[k]=String(v);},getAttribute:function(k){return k in a?a[k]:null;},
  addEventListener:function(t,f){this['on'+t]=f;}};}
var els={escucha:el(),'aj-voz':el()};function $(id){return els[id];}
var activa=0,desactiva=0;function activarEscucha(){activa++;}function desactivarEscucha(){desactiva++;}
""" + cuerpo("escuchaBoton") + "\n" + clic + r"""
escuchaBoton();var r={ini:els.escucha.getAttribute('aria-pressed')};
els.escucha.onclick.call(els.escucha);r.p1=els.escucha.getAttribute('aria-pressed');r.v1=ls['torre.voz'];r.c1=els['aj-voz'].checked;r.a=activa;r.t1=els.escucha.getAttribute('title');
els.escucha.onclick.call(els.escucha);r.p2=els.escucha.getAttribute('aria-pressed');r.v2=ls['torre.voz'];r.c2=els['aj-voz'].checked;r.d=desactiva;r.t2=els.escucha.getAttribute('title');
console.log(JSON.stringify(r));
"""
p = os.path.join(os.environ["T"], "sim.js"); open(p, "w").write(node)
s = subprocess.run(["node", p], capture_output=True, text=True)
import json
try: r = json.loads(s.stdout.strip().splitlines()[-1])
except Exception: r = {}; print(s.stderr[-400:])
debe("simulado: empieza sin pulsar", r.get("ini") == "false")
debe("simulado: primer clic activa", r.get("p1") == "true" and r.get("v1") == "1" and r.get("a") == 1 and r.get("c1") is True)
debe("simulado: segundo clic desactiva", r.get("p2") == "false" and r.get("v2") == "0" and r.get("d") == 1 and r.get("c2") is False)
debe("simulado: el título cambia con el estado", bool(r.get("t1")) and r.get("t1") != r.get("t2"))
print("\nTodo pasó." if not f else "\nHubo fallos.")
sys.exit(1 if f else 0)
PY
