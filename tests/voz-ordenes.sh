#!/usr/bin/env bash
# Órdenes de voz para todo lo que se hace con clics dentro de un agente: dictar una instrucción y
# enviarla, borrar el texto, abrir las pestañas laterales y cerrarlas, detener y encender el agente,
# pulsar teclas para responderle y pedir ayuda. Más la lista completa en el manual.
#
# Contrato que fijan estas pruebas:
#   claves    voz_o_<orden> (frases separadas por |, ya normalizadas) en los 5 idiomas para
#             ORDENES; viajan en data-textos como o_<orden> (data-frases no cambia). Textos de
#             respuesta TEXTOS en los 5 idiomas; voz_ok_pestana lleva {pestana}, voz_ok_tecla {tecla}.
#   JS puro   interpretarVoz con esas frases → accion dictar|enviar|borrar|cerrar_lateral|detener|
#             encender|ayuda, o accion 'pestana' con pestana terminal|archivos|cambios|pr|pruebas|
#             tarea, o accion 'tecla' con tecla Enter|Escape|1|2|3. Las órdenes de antes siguen igual.
#             dictadoVoz(texto, frases) → {texto, orden}: el texto dictado tal cual (antes de la
#             palabra «Dixi») y orden enviar|terminar|borrar si tras «Dixi» viene una de esas
#             frases; si tras «Dixi» no viene ninguna, todo es texto; solo «Dixi» no añade nada.
#   panel     vozOir usa dictadoVoz mientras se dicta; vozHacer atiende cada orden nueva; detener
#             pide confirmación de voz (vozPendiente); las teclas van por accion({proyecto, tecla}).
#   manual    es/en con la lista de todas las órdenes de voz.
#
#   tests/voz-ordenes.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-ordenes.XXXXXX")"
export AQUI SRC T PYTHONPATH="$SRC:$(dirname "$SRC")" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-vo-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Catálogos, panel y manual"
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
ORDENES = ("dictar", "enviar", "borrar", "terminar", "cerrar_lateral", "detener", "encender", "ayuda",
           "p_terminal", "p_archivos", "p_cambios", "p_pr", "p_pruebas", "p_tarea",
           "t_enter", "t_escape", "t_1", "t_2", "t_3")
TEXTOS = ("voz_ok_dictar", "voz_dictando", "voz_ok_enviar", "voz_nada_enviar", "voz_ok_borrar", "voz_ok_terminar",
          "voz_ok_pestana", "voz_ok_cerrar_lateral", "voz_nada_lateral", "voz_confirmar_detener", "voz_ok_detener",
          "voz_ok_encender", "voz_ya_encendido", "voz_ok_tecla", "voz_apagado", "voz_sin_agente", "voz_lista")
for i in IDIOMAS:
    c = panel.CAT[i]
    faltan = [k for k in tuple("voz_o_" + o for o in ORDENES) + TEXTOS if not c.get(k)]
    debe(f"/{i}/ voz_o_* y textos de respuesta", not faltan)
    if faltan:
        print("         faltan:", ", ".join(faltan))
    norm = [o for o in ORDENES if c.get("voz_o_" + o) and re.search(r"[^a-z0-9 |]", c["voz_o_" + o])]
    debe(f"/{i}/ frases ya normalizadas (minúsculas, sin acentos ni signos)", not norm)
    debe(f"/{i}/ voz_ok_pestana lleva {{pestana}} y voz_ok_tecla {{tecla}}",
         "{pestana}" in c.get("voz_ok_pestana", "") and "{tecla}" in c.get("voz_ok_tecla", ""))
    m = re.search(r'<[a-z]+ id="voz-estado"[^>]*>', panel.pagina(i))
    textos = json.loads(html.unescape(re.search(r'data-textos="([^"]*)"', m.group(0)).group(1)))
    debe(f"/{i}/ las frases viajan en data-textos como o_*", all(textos.get("o_" + o) == c.get("voz_o_" + o) for o in ORDENES))

js = panel.JS
i = js.index("function vozOir(")
oir = js[i:js.index("function vozHacer(", i)]
debe("vozOir usa dictadoVoz mientras se dicta", "dictadoVoz(" in oir)
j = js.index("function vozHacer(")
hacer = js[j:js.index("\n  }\n", j)]
debe("vozHacer atiende cada orden nueva",
     all("'%s'" % a in hacer for a in ("dictar", "enviar", "borrar", "cerrar_lateral", "detener", "encender", "ayuda", "pestana", "tecla")))
debe("detener pide confirmación de voz", re.search(r"'detener'.{0,400}vozPendiente=", hacer, re.S) is not None)
debe("las teclas van por accion({proyecto:sel,tecla:…})", "accion({proyecto:sel,tecla:" in hacer)
debe("las frases o_* se suman al intérprete", re.search(r"vozFrases=.*o_", js) is not None)

MANUAL = {
    "es": ["«Dixi, voy a dictar»", "«Dixi, envía»", "«Dixi, termina»", "«Dixi, borra el texto»", "«Dixi, abre la terminal»",
           "«Dixi, abre los archivos»", "«Dixi, abre los cambios»", "«Dixi, abre el PR»", "«Dixi, abre las pruebas»",
           "«Dixi, abre la tarea»", "«Dixi, cierra la pestaña»", "«Dixi, detén el agente»", "«Dixi, enciende el agente»",
           "«Dixi, pulsa Enter»", "«Dixi, pulsa Escape»", "«Dixi, opción uno»", "«Dixi, ayuda»",
           "«Dixi, abre los ajustes»", "«Dixi, siguiente agente»", "«Dixi, ejecutar seleccionados»"],
    "en": ["“Dixi, start dictating”", "“Dixi, send”", "“Dixi, stop dictating”", "“Dixi, clear the text”", "“Dixi, open the terminal”",
           "“Dixi, open the files”", "“Dixi, open the changes”", "“Dixi, open the PR”", "“Dixi, open the tests”",
           "“Dixi, open the task”", "“Dixi, close the tab”", "“Dixi, stop the agent”", "“Dixi, turn the agent on”",
           "“Dixi, press Enter”", "“Dixi, press Escape”", "“Dixi, option one”", "“Dixi, help”",
           "“Dixi, open settings”", "“Dixi, next agent”", "“Dixi, run selected”"],
}
for i, ruta in (("es", "docs/manual.es.md"), ("en", "docs/manual.md")):
    texto = open(os.path.join(os.environ["AQUI"], ruta), encoding="utf-8").read()
    faltan = [f for f in MANUAL[i] if f not in texto]
    debe(f"{ruta}: lista todas las órdenes de voz", not faltan)
    if faltan:
        print("         faltan:", ", ".join(faltan))

open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(js)
F = {}
for i in IDIOMAS:
    c = panel.CAT[i]
    f = {a: c["voz_f_" + a] for a in panel.VOZ_ACCIONES}
    f.update(siguiente=c.get("voz_n_siguiente", ""), anterior=c.get("voz_n_anterior", ""))
    f.update({o: c.get("voz_o_" + o, "") for o in ORDENES})
    F[i] = f
json.dump(F, open(os.path.join(os.environ["T"], "frases.json"), "w"), ensure_ascii=False)
sys.exit(1 if fallos else 0)
PY

echo "2. Intérprete y dictado (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/voz.js" <<'JS'
const fs=require('fs');
const js=fs.readFileSync(process.argv[2],'utf8'),F=JSON.parse(fs.readFileSync(process.argv[3],'utf8'));
const a=js.indexOf('function normalizarVoz('),b=js.indexOf('// ── Voz: escucha');
const V=new Function(js.slice(a,b)+';return {prepararFrases,interpretarVoz,dictadoVoz:typeof dictadoVoz==="function"?dictadoVoz:null};')();
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
const AG=['sys_SR22','sys_minutriapp','ecosystem_dixi','dixi-tower'];
const ESPERA={dictar:{accion:'dictar'},enviar:{accion:'enviar'},borrar:{accion:'borrar'},cerrar_lateral:{accion:'cerrar_lateral'},
  detener:{accion:'detener'},encender:{accion:'encender'},ayuda:{accion:'ayuda'},
  p_terminal:{accion:'pestana',pestana:'terminal'},p_archivos:{accion:'pestana',pestana:'archivos'},p_cambios:{accion:'pestana',pestana:'cambios'},
  p_pr:{accion:'pestana',pestana:'pr'},p_pruebas:{accion:'pestana',pestana:'pruebas'},p_tarea:{accion:'pestana',pestana:'tarea'},
  t_enter:{accion:'tecla',tecla:'Enter'},t_escape:{accion:'tecla',tecla:'Escape'},t_1:{accion:'tecla',tecla:'1'},t_2:{accion:'tecla',tecla:'2'},t_3:{accion:'tecla',tecla:'3'}};
const VIEJAS=['ajustes','nuevo','terminal','marcar_todos','marcar_seguros','ejecutar'];
for(const i of Object.keys(F)){
  const fr=V.prepararFrases(F[i]),d=F[i].despertar.split('|')[0],mal=[];
  for(const o of Object.keys(ESPERA)){
    for(const frase of String(F[i][o]||'').split('|').filter(Boolean)){
      const r=V.interpretarVoz(d+' '+frase,fr,AG,false),e=ESPERA[o];
      if(!(r.accion===e.accion&&(!e.pestana||r.pestana===e.pestana)&&(!e.tecla||r.tecla===e.tecla)))mal.push(`«${frase}» → ${r.accion}${r.pestana?'/'+r.pestana:''}${r.tecla?'/'+r.tecla:''} (esperaba ${o})`);
    }
  }
  debe(`/${i}/ cada frase de cada orden nueva da esa orden`,mal.length===0);
  mal.slice(0,6).forEach(m=>console.log('         '+m));
  const viejas=VIEJAS.filter(acc=>V.interpretarVoz(d+' '+F[i][acc].split('|')[0],fr,AG,false).accion!==acc);
  debe(`/${i}/ las órdenes de antes siguen igual`,viejas.length===0);
  if(viejas.length)console.log('         '+viejas.join(', '));
  if(V.dictadoVoz){
    const malD=[];
    for(const o of ['enviar','terminar','borrar'])for(const frase of String(F[i][o]||'').split('|').filter(Boolean)){
      const r=V.dictadoVoz('hola mundo '+d+' '+frase,fr);
      if(!(r.orden===o&&r.texto==='hola mundo'))malD.push(`«${frase}» → ${r.orden} «${r.texto}»`);
    }
    debe(`/${i}/ al dictar, «Dixi» + enviar/terminar/borrar cierra con esa orden`,malD.length===0);
    malD.slice(0,6).forEach(m=>console.log('         '+m));
  }
}
const es=V.prepararFrases(F.es),r=(t,desp=false)=>V.interpretarVoz(t,es,AG,desp);
debe('«Dixi abre el agente sys sr22» sigue abriendo el agente',r('Dixi abre el agente sys sr22').agente==='sys_SR22');
debe('«Dixi ejecuta en una terminal» sigue siendo terminal',r('Dixi ejecuta en una terminal').accion==='terminal');
debe('«Dixi, abre el PR» → pestaña pr (con mayúsculas y coma)',r('Dixi, abre el PR.').pestana==='pr');
debe('«Dixi, opción 2» → tecla 2',r('Dixi, opción 2').tecla==='2');
debe('«Dixi, detén el agente» → detener',r('Dixi, detén el agente').accion==='detener');
debe('«Dixi hazme un café» sigue siendo desconocida',r('Dixi hazme un café').accion==='desconocida');
debe('dictadoVoz existe',!!V.dictadoVoz);
if(V.dictadoVoz){
  const D=t=>V.dictadoVoz(t,es);
  let x=D('Arregla el Bug, por favor.');debe('dictado sin «Dixi»: todo es texto, tal cual',x.texto==='Arregla el Bug, por favor.'&&x.orden===null);
  x=D('Arregla el Bug, por favor. Dixi, envíalo');debe('texto y luego «Dixi, envíalo» → enviar con el texto antes',x.texto==='Arregla el Bug, por favor.'&&x.orden==='enviar');
  x=D('Dixi, termina.');debe('«Dixi, termina.» → terminar sin texto',x.texto===''&&x.orden==='terminar');
  x=D('Dixi borra todo');debe('«Dixi borra todo» → borrar',x.orden==='borrar');
  x=D('Dixi Tower es genial');debe('«Dixi» sin orden detrás: todo es texto',x.texto==='Dixi Tower es genial'&&x.orden===null);
  x=D('Dixi');debe('solo «Dixi» no añade nada',x.texto===''&&x.orden===null);
  x=V.dictadoVoz('Done with it. Dixi, send',V.prepararFrases(F.en));debe('en: «…Dixi, send» → enviar',x.texto==='Done with it.'&&x.orden==='enviar');
}
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/voz.js" "$T/panel.js" "$T/frases.json" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
