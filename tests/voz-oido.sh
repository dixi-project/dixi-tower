#!/usr/bin/env bash
# Voz: decir qué se oyó cuando no se entiende y aceptar «ajuste» en singular.
#
# Contrato que fijan estas pruebas:
#   oído      interpretarVoz devuelve `oido`: lo dicho después de «Dixi» (normalizado); cuando la
#             orden no se entiende, el panel muestra voz_no_entendi y voz_oido («Oí: «{texto}»»)
#   claves    voz_oido con {texto} en los 5 idiomas
#   frases    las órdenes de ajustes aceptan el singular: es «ajuste», en «setting», pt «ajuste»,
#             fr «reglage», de «einstellung» (además de lo que ya había)
#
#   tests/voz-oido.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-oido.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-oido-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Claves y panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, sys
sys.path.insert(0, os.environ["SRC"])
import panel
fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1
IDIOMAS = ("es", "en", "pt", "fr", "de")
debe("voz_oido con {texto} en los 5 idiomas", all("{texto}" in panel.CAT[i].get("voz_oido", "") for i in IDIOMAS))
debe("al no entender, el panel muestra lo que oyó", "vozT.oido" in panel.JS and "r.oido" in panel.JS)
ACC = ("despertar", "ajustes", "nuevo", "agente", "terminal", "marcar_todos", "marcar_seguros", "ejecutar", "si", "no")
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(panel.JS)
json.dump({i: {a: panel.CAT[i]["voz_f_" + a] for a in ACC} for i in IDIOMAS},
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
const V=new Function(js.slice(a,b)+';return {prepararFrases,interpretarVoz};')();
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
const fr=i=>V.prepararFrases(F[i]),r=(t,i='es')=>V.interpretarVoz(t,fr(i),['mi_app'],false);
let x=r('Dixi hazme un café');debe('orden desconocida trae lo oído: «hazme un cafe»',x.accion==='desconocida'&&x.oido==='hazme un cafe');
x=r('Dixi, abre ajustes');debe('«Dixi, abre ajustes» → ajustes',x.accion==='ajustes');
x=r('Dixi abre ajuste');debe('es: «Dixi abre ajuste» (singular) → ajustes',x.accion==='ajustes');
debe('en: «Dixi open setting» → ajustes',r('Dixi open setting','en').accion==='ajustes');
debe('pt: «Dixi abra ajuste» → ajustes',r('Dixi abra ajuste','pt').accion==='ajustes');
debe('fr: «Dixi ouvre le reglage» → ajustes',r('Dixi ouvre le réglage','fr').accion==='ajustes');
debe('de: «Dixi öffne Einstellung» → ajustes',r('Dixi öffne Einstellung','de').accion==='ajustes');
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/voz.js" "$T/panel.js" "$T/frases.json" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
