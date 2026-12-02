#!/usr/bin/env bash
# Órdenes por voz con la palabra «Dixi» (fase 1).
#
# El intérprete es una función pura del JS del panel y se prueba con Node con las frases de
# los catálogos reales. La escucha, la voz y los botones se comprueban por su estructura.
#
# Contrato que fijan estas pruebas:
#   JS puro   bloque entre `function normalizarVoz(` y `// ── Voz: escucha` con
#             prepararFrases(textos) y interpretarVoz(texto, frases, agentes, despierto)
#             → {despierta, accion, agente, opciones}; accion en ajustes|nuevo|agente|terminal|
#             marcar_todos|marcar_seguros|ejecutar|si|no|desconocida, o null si solo se dijo «Dixi»
#   escucha   solo reconocimiento en el equipo (processLocally); nunca en la nube; se pausa
#             mientras se dicta o mientras habla la voz; preferencias en localStorage
#             'torre.voz' y 'torre.voz.habla'
#   html      Configuración › Agentes trae #aj-voz y #aj-voz-habla; #voz-estado (role=status)
#             con data-frases y data-textos (JSON)
#   claves    voz_* en los 5 idiomas
#
#   tests/voz.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz.XXXXXX")"
export SRC T PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Estructura"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import html, json, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel

fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

IDIOMAS = ("es", "en", "pt", "fr", "de")
ACCIONES = ("despertar", "ajustes", "nuevo", "agente", "terminal", "marcar_todos", "marcar_seguros", "ejecutar", "si", "no")
TEXTOS = ("voz_activar", "voz_hablar", "voz_ayuda", "voz_no_local", "voz_descargando", "voz_escuchando", "voz_te_escucho",
          "voz_hola", "voz_no_entendi", "voz_ok_ajustes", "voz_ok_nuevo", "voz_ok_agente", "voz_agente_no",
          "voz_ok_terminal", "voz_nada_terminal", "voz_ok_marcar_todos", "voz_ok_marcar_seguros",
          "voz_confirmar_ejecutar", "voz_confirmar_riesgo", "voz_nada_seleccionado", "voz_ok_ejecutar", "voz_cancelado")
antes = fallos
for i in IDIOMAS:
    c = panel.CAT[i]
    for k in TEXTOS + tuple("voz_f_" + a for a in ACCIONES):
        if not c.get(k):
            debe("/%s/ falta %s" % (i, k), False)
debe("claves voz_* en los 5 idiomas", fallos == antes)
for i in IDIOMAS:
    h = panel.pagina(i)
    ini = h.index('id="pan-agentes"')
    agentes = h[ini:h.index('role="tabpanel"', ini + 10)]
    m = re.search(r'<[a-z]+ id="voz-estado"[^>]*>', h)
    ok = ('id="aj-voz"' in agentes and 'id="aj-voz-habla"' in agentes and m and 'role="status"' in m.group(0))
    if ok:
        frases = json.loads(html.unescape(re.search(r'data-frases="([^"]*)"', m.group(0)).group(1)))
        textos = json.loads(html.unescape(re.search(r'data-textos="([^"]*)"', m.group(0)).group(1)))
        ok = set(frases) == set(ACCIONES) and textos.get("hola") == panel.CAT[i]["voz_hola"]
    if not ok:
        debe("/%s/ interruptores en Configuración › Agentes y #voz-estado con frases y textos" % i, False)
debe("interruptores y #voz-estado en los 5 idiomas", fallos == antes)
js = panel.JS
debe("bloque puro del intérprete", "function normalizarVoz(" in js and "// ── Voz: escucha" in js
     and js.index("function normalizarVoz(") < js.index("// ── Voz: escucha"))
debe("solo reconocimiento en el equipo", "processLocally=true" in js and "processLocally:true" in js)
debe("no hay respaldo a la nube", "processLocally=false" not in js and "processLocally:false" not in js)
debe("preferencias en este navegador", "localStorage.getItem('torre.voz')" in js and "localStorage.getItem('torre.voz.habla')" in js)
debe("habla con speechSynthesis y deja de escuchar mientras", "speechSynthesis.speak(" in js and "onend" in js)
debe("se pausa al dictar", "pausarEscucha(" in js and "reanudarEscucha(" in js)
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(js)
json.dump({i: {a: panel.CAT[i]["voz_f_" + a] for a in ACCIONES} for i in IDIOMAS},
          open(os.path.join(os.environ["T"], "frases.json"), "w"), ensure_ascii=False)
sys.exit(1 if fallos else 0)
PY

echo "2. Intérprete (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/voz.js" <<'JS'
const fs=require('fs');
const js=fs.readFileSync(process.argv[2],'utf8'),F=JSON.parse(fs.readFileSync(process.argv[3],'utf8'));
const a=js.indexOf('function normalizarVoz('),b=js.indexOf('// ── Voz: escucha');
if(a<0||b<0||b<a)throw new Error('no encontré el bloque del intérprete');
const V=new Function(js.slice(a,b)+';return {normalizarVoz,prepararFrases,interpretarVoz};')();
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
const AG=['sys_sr22','sys_minutriapp','ecosystem_dixi','dixi-tower'];
const es=V.prepararFrases(F.es),en=V.prepararFrases(F.en);
const r=(t,fr=es,desp=false)=>V.interpretarVoz(t,fr,AG,desp);
debe('normaliza acentos, mayúsculas y puntuación',V.normalizarVoz('¡Dixi: Configuración!')==='dixi configuracion');
let x=r('Dixi abre el agente sus sr 22');debe('«Dixi abre el agente sus sr 22» → sys_sr22',x.despierta&&x.accion==='agente'&&x.agente==='sys_sr22');
x=r('dixi abre el agente minutri app');debe('«minutri app» → sys_minutriapp',x.accion==='agente'&&x.agente==='sys_minutriapp');
x=r('Dixi abre el agente pepito');debe('agente inexistente: sin agente y sin opciones',x.accion==='agente'&&!x.agente&&x.opciones.length===0);
x=r('Dixi abre el agente dixi');debe('nombre ambiguo: ofrece opciones en vez de adivinar',x.accion==='agente'&&!x.agente&&x.opciones.length>=2);
debe('«Dixie, abre los ajustes» → ajustes',r('Dixie, abre los ajustes.').accion==='ajustes');
debe('«Dixi vamos a crear un nuevo agente» → nuevo',r('Dixi vamos a crear un nuevo agente').accion==='nuevo');
debe('«Dixi: ejecuta en una terminal» → terminal',r('Dixi: ejecuta en una terminal').accion==='terminal');
debe('«Dixi marca todos los checks» → marcar_todos',r('Dixi marca todos los checks').accion==='marcar_todos');
debe('«… salvo los de riesgo» → marcar_seguros',r('Dixi marca todos los checks salvo los de riesgo').accion==='marcar_seguros');
debe('«Dixi ejecutar seleccionados» → ejecutar',r('Dixi ejecutar seleccionados').accion==='ejecutar');
x=r('Dixi');debe('solo «Dixi»: despierta sin orden (saluda y escucha)',x.despierta&&x.accion===null);
debe('la palabra puede ir en medio: «oye Dixi abre los ajustes»',r('oye Dixi abre los ajustes').accion==='ajustes');
x=r('abre los ajustes');debe('sin «Dixi» y sin estar despierto, no hace nada',!x.despierta&&x.accion===null);
debe('despierto (tras el saludo), la orden va sin «Dixi»',r('abre los ajustes',es,true).accion==='ajustes');
debe('despierto: «sí» confirma',r('sí',es,true).accion==='si');
debe('despierto: «no, cancela» cancela',r('no, cancela',es,true).accion==='no');
debe('orden desconocida',r('Dixi hazme un café').accion==='desconocida');
debe('«Dixi» dentro de «ecosystem_dixi» no despierta por sí solo',!r('abre ecosystem dixi').despierta||r('abre ecosystem dixi').accion!=='ajustes');
debe('en: «Dixie open settings» → ajustes',r('Dixie open settings',en).accion==='ajustes');
debe('en: «Dixi check all except risky ones» → marcar_seguros',r('Dixi check all except risky ones',en).accion==='marcar_seguros');
debe('en: «Dixi run selected» → ejecutar',r('Dixi run selected',en).accion==='ejecutar');
for(const i of Object.keys(F)){
  const fr=V.prepararFrases(F[i]);
  const ok=['ajustes','nuevo','terminal','marcar_todos','marcar_seguros','ejecutar'].every(acc=>{
    const frase=F[i][acc].split('|')[0];const d=F[i].despertar.split('|')[0];
    return V.interpretarVoz(d+' '+frase,fr,AG,false).accion===acc;});
  debe(`/${i}/ la primera frase de cada orden se reconoce`,ok);
}
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/voz.js" "$T/panel.js" "$T/frases.json" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
