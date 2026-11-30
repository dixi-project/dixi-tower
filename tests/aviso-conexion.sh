#!/usr/bin/env bash
# Aviso de conexión del panel: un fallo suelto no alarma. Si los fallos siguen 3 s sale
# «reconectando» en gris; a los 15 s, el aviso rojo con la instrucción. Una respuesta
# buena lo quita. Corre el JavaScript real que sirve el panel, con un reloj simulado.
#
# Necesita node; sin él se omite.
#
#   tests/aviso-conexion.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
command -v node >/dev/null 2>&1 || { echo "(omitida: falta node)"; exit 0; }
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-aviso.XXXXXX")"
trap 'rm -rf "$T"' EXIT
export SRC T DIXI_TOWER_HOME="$T/datos"

python3 -B - <<'PY' || { echo "no se pudo generar la página"; exit 1; }
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    assert 'id="fuera" role="status"' in h and 'class="f-suave"' in h and 'class="f-duro"' in h, i
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(
    "\n;\n".join(re.findall(r"<script[^>]*>(.*?)</script>", panel.pagina("es"), re.S)))
PY

node --check "$T/panel.js" || { echo "el JavaScript del panel no es válido"; exit 1; }
cat > "$T/aviso.js" <<'JS'
const fs=require('fs');const js=fs.readFileSync(process.argv[2],'utf8');
const a=js.indexOf('var caidaDesde=0'),b=js.indexOf('function traer(ruta)');
if(a<0||b<0)throw new Error('no encontré el bloque del aviso');
let ahora=0,tick=null;const cls=new Set();let rol='status';
const fuera={classList:{add:c=>cls.add(c),remove:c=>cls.delete(c),toggle:(c,s)=>s?cls.add(c):cls.delete(c)},setAttribute:(k,v)=>{rol=v;}};
const Date_={now:()=>ahora};
const setInterval_=(f)=>{tick=f;return 1;},clearInterval_=()=>{tick=null;};
const hora=()=>{};
const {mal,vivo,bien}=new Function('fuera','Date','setInterval','clearInterval','hora',js.slice(a,b)+';return {mal,vivo,bien};')(fuera,Date_,setInterval_,clearInterval_,hora);
const avanza=ms=>{for(let i=0;i<ms/1000;i++){ahora+=1000;if(tick)tick();}};
const est=()=>!cls.has('visible')?'oculto':cls.has('suave')?'suave':'rojo';
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
ahora=1e6;
mal();debe('un fallo suelto no muestra nada',est()==='oculto');
avanza(2000);mal();debe('a los 2 s de fallos sigue oculto',est()==='oculto');
avanza(1000);debe('a los 3 s muestra «reconectando» en gris, con role=status',est()==='suave'&&rol==='status');
avanza(11000);mal();debe('a los 14 s sigue en gris',est()==='suave');
avanza(1000);debe('a los 15 s pasa al aviso rojo, con role=alert',est()==='rojo'&&rol==='alert');
vivo();debe('una respuesta buena lo quita y detiene el reloj',est()==='oculto'&&tick===null);
avanza(20000);debe('sin fallos nuevos no reaparece',est()==='oculto');
mal();avanza(1000);vivo();avanza(5000);debe('un reinicio del panel de 1 s no muestra nada',est()==='oculto');
mal();avanza(4000);debe('una caída nueva empieza otra vez en gris',est()==='suave');
bien();debe('bien() también lo quita',est()==='oculto');
console.log(f?`\n${f} fallos.`:'\nTodo pasó.');process.exit(f?1:0);
JS
node "$T/aviso.js" "$T/panel.js"
