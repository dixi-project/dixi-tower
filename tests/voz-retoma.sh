#!/usr/bin/env bash
# Voz: tras responder en voz alta, la escucha siempre se retoma.
#
# Chrome a veces no dispara `onend` de un SpeechSynthesisUtterance que nadie más referencia (lo
# recoge el recolector de basura): el panel se quedaba esperando con la escucha parada y, tras
# el saludo de «Dixi», ya no oía la orden.
#
# Contrato que fijan estas pruebas (vozDecir, en la parte de escucha del JS del panel):
#   - guarda la frase que está diciendo en una variable fuera de la función (vozFrase=u)
#   - tiene un plan B por tiempo: setTimeout(fin, …) según el largo del texto, con tope
#   - fin solo actúa una vez (si ya volvió onend, el plan B no hace nada) y suelta la referencia
#   - prueba de comportamiento con Node: con una voz falsa que nunca dispara onend, la escucha
#     vuelve a arrancar y se ejecuta `luego`
#
#   tests/voz-retoma.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-retoma.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-ret-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

python3 -B -c "import sys,os; sys.path.insert(0,os.environ['SRC']); import panel; open(os.path.join(os.environ['T'],'panel.js'),'w',encoding='utf-8').write(panel.JS)" || exit 1

echo "1. Estructura"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys
js = open(os.path.join(os.environ["T"], "panel.js"), encoding="utf-8").read()
i = js.find("function vozDecir(")
cuerpo = js[i:js.find("\n  function ", i + 10)] if i >= 0 else ""
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
debe("guarda la frase fuera de la función", "vozFrase=u" in cuerpo and re.search(r"\bvozFrase\s*=\s*null", js) is not None)
debe("plan B por tiempo: setTimeout(fin, …)", re.search(r"setTimeout\(fin\s*,", cuerpo) is not None)
debe("fin solo actúa una vez", "if(!vozHablando)return" in cuerpo.replace(" ", ""))
sys.exit(1 if f else 0)
PY

echo "2. Comportamiento (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/ret.js" <<'JS'
const fs=require('fs');const js=fs.readFileSync(process.argv[2],'utf8');
const i=js.indexOf('function vozDecir(');const fin=js.indexOf('\n  function ',i+10);
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
if(i<0){debe('vozDecir existe',false);process.exit(1);}
const cuerpo=js.slice(i,fin);
// Entorno mínimo: una voz que nunca avisa del final y relojes acelerados.
const timers=[];let arranques=0,luego=0,detenidos=0,mostrado='';
const env={
  localStorage:{getItem:()=>null},document:{documentElement:{dataset:{voz:'es-ES'}}},
  window:{speechSynthesis:{}},speechSynthesis:{cancel(){},speak(u){/* nunca llama a u.onend */}},
  SpeechSynthesisUtterance:function(t){this.text=t;},
  setTimeout:(fn,ms)=>{timers.push({fn,ms});return timers.length;},clearTimeout:()=>{},
  vozMostrar:(t)=>{mostrado=t;},vozDetener:()=>{detenidos++;},vozArrancar:()=>{arranques++;}
};
const src='var vozHablando=false,vozFrase=null;'+cuerpo+';return {decir:vozDecir,estado:()=>({vozHablando,vozFrase})};';
const nombres=Object.keys(env);
const M=new Function(...nombres,src)(...nombres.map(k=>env[k]));
M.decir('Hola, ¿en qué te puedo ayudar?',()=>{luego++;});
debe('mientras habla, deja de escuchar',M.estado().vozHablando===true&&detenidos===1);
debe('guarda la frase mientras suena',M.estado().vozFrase!==null);
const plan=timers.find(t=>t.ms>0);
debe('programa un plan B con tope razonable (≤ 20 s)',!!plan&&plan.ms<=20000);
if(plan)plan.fn();
debe('sin onend, el plan B retoma la escucha',arranques===1&&luego===1&&M.estado().vozHablando===false);
debe('y suelta la frase',M.estado().vozFrase===null);
if(plan)plan.fn();
debe('fin no actúa dos veces',arranques===1&&luego===1);
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/ret.js" "$T/panel.js" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
