#!/usr/bin/env bash
# Órdenes por voz «Dixi, siguiente agente» y «Dixi, agente anterior».
#
# Contrato que fijan estas pruebas:
#   claves    voz_n_siguiente y voz_n_anterior (frases separadas por |) en los 5 idiomas; viajan
#             en data-textos de #voz-estado (como n_siguiente y n_anterior), sin cambiar las
#             acciones de data-frases
#   JS puro   en el bloque del intérprete (entre `function normalizarVoz(` y `// ── Voz: escucha`):
#             - interpretarVoz con frases.siguiente/frases.anterior → accion 'agente' y paso 1 o -1,
#               también cuando la frase dice «agente» («abre el agente anterior»); sin ellas, igual
#               que antes (abrir por nombre no lleva paso)
#             - pasoAgente(nombres, actual, paso) → el nombre al que ir en la lista visible, con
#               vuelta al principio o al final; sin actual, el primero (paso 1) o el último (-1);
#               lista vacía → null
#   panel     la escucha añade esas frases a las de data-frases y abre el agente con pasoAgente
#             sobre los agentes visibles
#
#   tests/voz-siguiente.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-siguiente.XXXXXX")"
export SRC T PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-sig-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Claves y panel"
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
debe("voz_n_siguiente y voz_n_anterior en los 5 idiomas",
     all(panel.CAT[i].get("voz_n_siguiente") and panel.CAT[i].get("voz_n_anterior") for i in IDIOMAS))
ok = True
for i in IDIOMAS:
    m = re.search(r'<[a-z]+ id="voz-estado"[^>]*>', panel.pagina(i))
    frases = json.loads(html.unescape(re.search(r'data-frases="([^"]*)"', m.group(0)).group(1)))
    textos = json.loads(html.unescape(re.search(r'data-textos="([^"]*)"', m.group(0)).group(1)))
    ok = ok and set(frases) == set(ACCIONES) and textos.get("n_siguiente") == panel.CAT[i].get("voz_n_siguiente", "-") \
        and textos.get("n_anterior") == panel.CAT[i].get("voz_n_anterior", "-")
debe("viajan en data-textos y data-frases sigue con las mismas acciones", ok)
js = panel.JS
debe("la escucha añade las frases de siguiente y anterior", "vozT.n_siguiente" in js and "vozT.n_anterior" in js)
debe("el panel abre el agente con pasoAgente sobre los visibles", "pasoAgente(visibles()" in js)
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(js)
json.dump({i: dict({a: panel.CAT[i]["voz_f_" + a] for a in ACCIONES},
                   siguiente=panel.CAT[i].get("voz_n_siguiente", ""), anterior=panel.CAT[i].get("voz_n_anterior", ""))
           for i in IDIOMAS}, open(os.path.join(os.environ["T"], "frases.json"), "w"), ensure_ascii=False)
sys.exit(1 if fallos else 0)
PY

echo "2. Intérprete y paso (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/voz.js" <<'JS'
const fs=require('fs');
const js=fs.readFileSync(process.argv[2],'utf8'),F=JSON.parse(fs.readFileSync(process.argv[3],'utf8'));
const a=js.indexOf('function normalizarVoz('),b=js.indexOf('// ── Voz: escucha');
let V;
try{V=new Function(js.slice(a,b)+';return {prepararFrases,interpretarVoz,pasoAgente};')();}
catch(e){console.log('  FAIL bloque del intérprete con pasoAgente: '+e.message);process.exit(1);}
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
const AG=['sys_sr22','sys_minutriapp','ecosystem_dixi','dixi-tower'];
const es=V.prepararFrases(F.es),en=V.prepararFrases(F.en);
const r=(t,fr=es,desp=false)=>V.interpretarVoz(t,fr,AG,desp);
let x=r('Dixi, siguiente agente');debe('«Dixi, siguiente agente» → agente, paso 1',x.accion==='agente'&&x.paso===1);
x=r('Dixi abre el siguiente agente');debe('«Dixi abre el siguiente agente» → paso 1',x.accion==='agente'&&x.paso===1);
x=r('Dixi abre el agente anterior');debe('«Dixi abre el agente anterior» → paso -1',x.accion==='agente'&&x.paso===-1);
x=r('Dixi el anterior');debe('«Dixi el anterior» → paso -1',x.accion==='agente'&&x.paso===-1);
x=r('siguiente agente',es,true);debe('despierto, sin «Dixi»: «siguiente agente» → paso 1',x.accion==='agente'&&x.paso===1);
x=r('Dixi abre el agente sus sr 22');debe('por nombre sigue igual y sin paso',x.accion==='agente'&&x.agente==='sys_sr22'&&!x.paso);
debe('las demás órdenes no cambian',r('Dixi abre los ajustes').accion==='ajustes'&&!r('Dixi abre los ajustes').paso);
x=r('siguiente agente');debe('sin «Dixi» y sin estar despierto, no hace nada',!x.despierta&&x.accion===null);
const sinNav=V.prepararFrases(Object.fromEntries(Object.entries(F.es).filter(([k])=>k!=='siguiente'&&k!=='anterior')));
x=V.interpretarVoz('Dixi abre el agente sus sr 22',sinNav,AG,false);debe('sin frases de navegación, igual que antes',x.accion==='agente'&&x.agente==='sys_sr22');
debe('en: «Dixi next agent» → paso 1',r('Dixi next agent',en).paso===1);
debe('en: «Dixi previous agent» → paso -1',r('Dixi previous agent',en).paso===-1);
for(const i of Object.keys(F)){
  const fr=V.prepararFrases(F[i]),d=F[i].despertar.split('|')[0];
  const s=V.interpretarVoz(d+' '+F[i].siguiente.split('|')[0],fr,AG,false),p=V.interpretarVoz(d+' '+F[i].anterior.split('|')[0],fr,AG,false);
  debe(`/${i}/ la primera frase de siguiente y de anterior se reconoce`,s.accion==='agente'&&s.paso===1&&p.accion==='agente'&&p.paso===-1);
}
const L=['a','b','c'],P=V.pasoAgente;
debe('pasoAgente: siguiente de b es c',P(L,'b',1)==='c');
debe('pasoAgente: siguiente del último vuelve al primero',P(L,'c',1)==='a');
debe('pasoAgente: anterior del primero va al último',P(L,'a',-1)==='c');
debe('pasoAgente: sin actual, el primero o el último',P(L,null,1)==='a'&&P(L,null,-1)==='c');
debe('pasoAgente: actual fuera de la lista (filtrado), el primero o el último',P(L,'x',1)==='a'&&P(L,'x',-1)==='c');
debe('pasoAgente: lista vacía → null',P([],'a',1)===null);
debe('pasoAgente: un solo agente se queda en él',P(['a'],'a',1)==='a');
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/voz.js" "$T/panel.js" "$T/frases.json" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
