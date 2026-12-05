#!/usr/bin/env bash
# Apodos de los agentes: un nombre corto, único y editable para reconocerlos (también por voz).
#
# El nombre del agente es su identificador (archivo de estado, ventana de tmux, worktree) y sale
# de la carpeta del proyecto, así que no se cambia: el apodo va aparte y se puede quitar.
#
# Contrato que fijan estas pruebas:
#   panel     apodos() → {agente: apodo}, solo de agentes con estado; se guarda en
#             $DIXI_TOWER_HOME/apodos.json. api_apodo(datos, idioma) para POST /api/apodo
#             {agente, apodo}: 200 {apodo}; apodo vacío lo quita; agente sin estado → 404;
#             apodo de más de APODO_MAX (40) caracteres o sin letras ni números → 400 {mensaje};
#             apodo que ya usa otro agente, o igual al nombre de otro agente (sin distinguir
#             mayúsculas, acentos ni signos) → 409 {mensaje con el otro agente}.
#   ligero    cada agente trae "apodo".
#   lista     el botón lleva data-apodo; .n muestra el apodo (o el nombre si no hay);
#             title y data-busca llevan nombre y apodo; data-nombre ordena por apodo.
#   ficha     <h2> con el apodo y el nombre en .id-agente; botón [data-apodo-editar] y un
#             <form class="apodo-form" hidden> con <input name="apodo" maxlength="40">.
#   claves    apodo_* en los 5 idiomas.
#   voz       interpretarVoz acepta agentes como texto o {n, voz:[nombres]}; devuelve siempre
#             el nombre (n). También casa con una palabra del nombre de 4+ letras («sr22» en
#             «sys_SR22»). En español entiende «la gente» por «el agente». vozOir pasa el
#             apodo de cada agente (dataset.apodo).
#
#   tests/apodos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-apodos.XXXXXX")"
export SRC T PYTHONPATH="$SRC:$(dirname "$SRC")" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-apodos-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
for a in sys_SR22 sys_iadev ecosystem_dixi; do
  printf '{"proyecto":"%s","estado":"trabajando","titulo":"Tarea de %s"}' "$a" "$a" > "$T/datos/estado/$a.json"
done
fallos=0

echo "1. Servidor, lista y ficha"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

api = lambda d: panel.api_apodo(d, "es")
debe("sin apodos al principio", panel.apodos() == {})
c, r = api({"agente": "sys_SR22", "apodo": "  sr22 "})
debe("guardar un apodo → 200 y recortado", c == 200 and r.get("apodo") == "sr22")
debe("apodos() lo devuelve", panel.apodos() == {"sys_SR22": "sr22"})
ruta = os.path.join(os.environ["DIXI_TOWER_HOME"], "apodos.json")
debe("se guarda en apodos.json", json.load(open(ruta, encoding="utf-8")) == {"sys_SR22": "sr22"})
c, r = api({"agente": "sys_SR22", "apodo": "SR22"})
debe("el mismo agente puede cambiar mayúsculas de su apodo", c == 200 and panel.apodos()["sys_SR22"] == "SR22")
c, r = api({"agente": "sys_iadev", "apodo": "sr-22"})
debe("apodo repetido (sin distinguir signos) → 409 con el otro agente", c == 409 and "sys_SR22" in r.get("mensaje", ""))
c, r = api({"agente": "sys_iadev", "apodo": "Ecosystem Dixi"})
debe("apodo igual al nombre de otro agente → 409", c == 409 and "ecosystem_dixi" in r.get("mensaje", ""))
c, r = api({"agente": "sys_iadev", "apodo": "x" * 41})
debe("apodo de más de 40 caracteres → 400", c == 400 and r.get("mensaje"))
c, r = api({"agente": "sys_iadev", "apodo": "¡¿—?!"})
debe("apodo sin letras ni números → 400", c == 400 and r.get("mensaje"))
c, r = api({"agente": "fantasma", "apodo": "f"})
debe("agente sin estado → 404", c == 404)
c, r = api({"agente": "../x", "apodo": "f"})
debe("nombre de agente no válido → 404", c == 404)
c, r = api({"agente": "sys_iadev", "apodo": 7})
debe("apodo que no es texto → 400", c == 400)
c, r = api({"agente": "sys_iadev", "apodo": "Motor"})
debe("otro apodo distinto → 200", c == 200)
c, r = api({"agente": "sys_iadev", "apodo": ""})
debe("apodo vacío lo quita", c == 200 and "sys_iadev" not in panel.apodos())
# Un agente eliminado no reserva su apodo.
json.dump({"sys_SR22": "SR22", "borrado": "viejo"}, open(ruta, "w", encoding="utf-8"))
debe("apodos() ignora agentes sin estado", panel.apodos() == {"sys_SR22": "SR22"})
c, r = api({"agente": "sys_iadev", "apodo": "viejo"})
debe("el apodo de un agente eliminado se puede reutilizar", c == 200)
api({"agente": "sys_iadev", "apodo": ""})

a = {x["agente"]: x for x in panel.ligero()}
debe("ligero() trae el apodo", a["sys_SR22"].get("apodo") == "SR22" and a["sys_iadev"].get("apodo") == "")

for i in ("es", "en", "pt", "fr", "de"):
    h = panel.lista(i)
    b = re.search(r'<button[^>]*data-p="sys_SR22"[^>]*>.*?</button>', h, re.S)
    ok = bool(b)
    if ok:
        t = b.group(0)
        ok = ('data-apodo="SR22"' in t and '<span class="n">SR22</span>' in t
              and re.search(r'title="[^"]*sys_SR22[^"]*SR22|title="[^"]*SR22[^"]*sys_SR22', t)
              and re.search(r'data-busca="[^"]*sys_sr22[^"]*"', t) and re.search(r'data-busca="[^"]*\bsr22\b', t)
              and 'data-nombre="sr22"' in t)
    otro = re.search(r'<button[^>]*data-p="sys_iadev"[^>]*>.*?</button>', h, re.S)
    ok = ok and otro and 'data-apodo=""' in otro.group(0) and '<span class="n">sys_iadev</span>' in otro.group(0)
    debe(f"/{i}/ lista: apodo visible, en el título, la búsqueda y el orden", bool(ok))
    f = panel.ficha(i, "sys_SR22")
    ok = (re.search(r'<h2>SR22 ?<span class="id-agente">sys_SR22</span></h2>', f)
          and "data-apodo-editar" in f
          and re.search(r'<form class="apodo-form"[^>]*hidden', f)
          and re.search(r'<input[^>]*name="apodo"[^>]*maxlength="40"', f)
          and 'value="SR22"' in f)
    debe(f"/{i}/ ficha: apodo, nombre, botón y formulario", bool(ok))
    f2 = panel.ficha(i, "sys_iadev")
    debe(f"/{i}/ ficha sin apodo: solo el nombre", "<h2>sys_iadev</h2>" in f2 and "data-apodo-editar" in f2)
    faltan = [k for k in ("apodo_boton", "apodo_etiqueta", "apodo_ayuda", "apodo_guardar", "apodo_cancelar",
                          "apodo_repetido", "apodo_invalido") if not panel.CAT[i].get(k)]
    debe(f"/{i}/ claves apodo_*", not faltan)
    debe(f"/{i}/ apodo_repetido lleva {{agente}}", "{agente}" in panel.CAT[i].get("apodo_repetido", ""))

debe("POST /api/apodo enrutado", 'self.path == "/api/apodo"' in open(panel.__file__, encoding="utf-8").read())
js = panel.JS
debe("el JS envía el apodo a /api/apodo", "/api/apodo" in js and "data-apodo-editar" in js)
i = js.index("function vozOir(")
debe("vozOir pasa el apodo de cada agente", "dataset.apodo" in js[i:js.index("function vozHacer(", i)])
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(js)
json.dump({i: {k[6:]: v for k, v in panel.CAT[i].items() if k.startswith("voz_f_")} for i in ("es", "en")},
          open(os.path.join(os.environ["T"], "frases.json"), "w"), ensure_ascii=False)
sys.exit(1 if fallos else 0)
PY

echo "2. Voz con apodos (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/voz.js" <<'JS'
const fs=require('fs');
const js=fs.readFileSync(process.argv[2],'utf8'),F=JSON.parse(fs.readFileSync(process.argv[3],'utf8'));
const a=js.indexOf('function normalizarVoz('),b=js.indexOf('// ── Voz: escucha');
const V=new Function(js.slice(a,b)+';return {prepararFrases,interpretarVoz};')();
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
const es=V.prepararFrases(F.es),en=V.prepararFrases(F.en);
const CON=[{n:'sys_SR22',voz:['sys_SR22','SR22']},'sys_minutriapp','ecosystem_dixi','dixi-tower',{n:'sys_iadev',voz:['sys_iadev','Motor']}];
const SIN=['sys_SR22','sys_minutriapp','ecosystem_dixi','dixi-tower','sys_iadev'];
const r=(t,ag=CON,fr=es)=>V.interpretarVoz(t,fr,ag,false);
let x=r('Dixi abre el agente sr22');debe('por apodo: «abre el agente sr22» → sys_SR22',x.accion==='agente'&&x.agente==='sys_SR22');
x=r('Dixi abre el agente motor');debe('por apodo: «abre el agente motor» → sys_iadev (devuelve el nombre)',x.agente==='sys_iadev');
x=r('Dixi abre la gente CIS sr22');debe('«abre la gente CIS sr22» → sys_SR22',x.accion==='agente'&&x.agente==='sys_SR22');
x=r('Dixi abre la gente CIS sr22',SIN);debe('sin apodo, casa con la palabra «sr22» del nombre',x.agente==='sys_SR22');
x=r('Dixi abre el agente sys minutri app');debe('el nombre completo sigue valiendo',x.agente==='sys_minutriapp');
x=r('Dixi abre el agente sys',SIN);debe('una palabra de menos de 4 letras no basta para elegir',x.accion==='agente'&&!x.agente);
x=r('Dixi abre el agente pepito');debe('inexistente: sin agente ni opciones',x.accion==='agente'&&!x.agente&&x.opciones.length===0);
x=r('Dixi abre el agente dixi');
debe('ambiguo: opciones con nombres, sin repetir',!x.agente&&x.opciones.length>=2&&x.opciones.every(o=>typeof o==='string')&&new Set(x.opciones).size===x.opciones.length);
x=r('Dixi open agent sr22',CON,en);debe('en: «open agent sr22» → sys_SR22',x.agente==='sys_SR22');
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/voz.js" "$T/panel.js" "$T/frases.json" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
