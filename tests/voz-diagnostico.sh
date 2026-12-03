#!/usr/bin/env bash
# Voz: «Mostrar lo que oye» enseña también qué le pasa al reconocimiento, para saber por qué una
# orden no llega (micrófono, sonido, voz, texto provisional, errores, reinicios), y «Dixi, abre
# los ajustes» con los ajustes ya abiertos lo dice en vez de no hacer nada.
#
# Contrato que fijan estas pruebas:
#   catálogos voz_d_audio, voz_d_sonido, voz_d_habla, voz_d_provisional (con {texto}),
#             voz_d_error (con {error}), voz_d_reinicio (con {n}) y voz_ajustes_abiertos, en los
#             5 idiomas
#   js        vozDiag(t) solo muestra algo con 'torre.voz.ver' = '1';
#             vozArrancar pide resultados provisionales (interimResults) solo con 'torre.voz.ver'
#             = '1', muestra los provisionales con vozT.d_provisional y solo interpreta los
#             finales (vozOir); engancha onaudiostart, onsoundstart y onspeechstart a vozDiag;
#             onerror muestra cualquier error con vozT.d_error; onend cuenta los reinicios
#             (vozT.d_reinicio)
#             vozHacer: con el diálogo de ajustes ya abierto (aj.open) responde
#             vozT.ajustes_abiertos
#   prueba    con un reconocimiento simulado en Node: provisionales a la vista sin actuar, el
#             final actúa, los eventos y errores se ven, y sin la casilla no se ve nada de eso
#
#   tests/voz-diagnostico.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-diag.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-diag-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Catálogos y código"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
CLAVES = {"voz_d_audio": "", "voz_d_sonido": "", "voz_d_habla": "", "voz_d_provisional": "{texto}",
          "voz_d_error": "{error}", "voz_d_reinicio": "{n}", "voz_ajustes_abiertos": ""}
debe("claves de diagnóstico en los 5 idiomas", all(panel.CAT[i].get(k) and m in panel.CAT[i][k]
     for i in ("es", "en", "pt", "fr", "de") for k, m in CLAVES.items()))
js = panel.JS.replace(" ", "")
def cuerpo(nombre, fin):
    i = js.find("function" + nombre + "(")
    return js[i:js.find("function" + fin + "(", i)] if i >= 0 else ""
d = cuerpo("vozDiag", "vozSoltarMic") or cuerpo("vozDiag", "vozDetener")
debe("vozDiag solo con «Mostrar lo que oye»", "localStorage.getItem('torre.voz.ver')==='1'" in d)
a = cuerpo("vozArrancar", "pausarEscucha")
debe("provisionales solo con la casilla", "interimResults=localStorage.getItem('torre.voz.ver')==='1'" in a)
debe("muestra los provisionales e interpreta solo los finales", "vozT.d_provisional" in a and "isFinal" in a and "vozOir(" in a)
debe("eventos de audio, sonido y voz", all(x in a for x in ("onaudiostart", "onsoundstart", "onspeechstart")))
debe("errores y reinicios a la vista", "vozT.d_error" in a and "vozT.d_reinicio" in a)
h = cuerpo("vozHacer", "activarEscucha")
debe("con los ajustes abiertos lo dice", "aj.open" in h and "vozT.ajustes_abiertos" in h)
sys.exit(1 if f else 0)
PY

echo "2. Reconocimiento simulado"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
import panel
js = panel.JS
a = js.index("// ── Voz: escucha.")
b = js.index("function activarEscucha")
open(os.path.join(os.environ["T"], "voz.js"), "w", encoding="utf-8").write(js[a:b])
open(os.path.join(os.environ["T"], "frases.json"), "w", encoding="utf-8").write(
    __import__("json").dumps({x: panel.CAT["es"]["voz_f_" + x] for x in panel.VOZ_ACCIONES}, ensure_ascii=False))
open(os.path.join(os.environ["T"], "textos.json"), "w", encoding="utf-8").write(
    __import__("json").dumps({k[4:]: v for k, v in panel.CAT["es"].items() if k.startswith("voz_") and not k.startswith("voz_f_")}, ensure_ascii=False))
i = js.index("function normalizarVoz"); j = js.index("// El agente al que ir desde")
open(os.path.join(os.environ["T"], "interprete.js"), "w", encoding="utf-8").write(js[i:j] + js[j:a])
PY
if command -v node >/dev/null; then
node - <<'JS' || fallos=$((fallos + 1))
const fs = require("fs"), T = process.env.T;
let f = 0;
const debe = (n, c) => { console.log((c ? "  ok   " : "  FAIL ") + n); if (!c) f++; };
const ls = {"torre.voz.habla": "0"};
const estado = {textContent: "", hidden: true, dataset: {
  textos: fs.readFileSync(T + "/textos.json", "utf8"), frases: fs.readFileSync(T + "/frases.json", "utf8")}};
const aj = {open: false};
let abiertos = 0, ultimo = null;
function Rec() { ultimo = this; }
Rec.prototype.start = function () {}; Rec.prototype.abort = function () {};
const ctx = {
  localStorage: {getItem: k => (k in ls ? ls[k] : null), setItem: (k, v) => { ls[k] = String(v); }},
  window: {}, document: {documentElement: {dataset: {voz: "es-ES"}}}, setTimeout: () => 0,
  Rec, aj, $: id => (id === "voz-estado" ? estado : {click() {}}),
  abrirMic: () => ({then: fn => fn(null)}), idiomaVoz: () => "es-ES",
  abrirAjustes: () => { abiertos++; }, items: () => [], visibles: () => [], elegir() {}, sel: null,
  elegidos: () => [], shProps: {querySelectorAll: () => []}, bEj: null, pEj: null,
};
const codigo = fs.readFileSync(T + "/interprete.js", "utf8") + fs.readFileSync(T + "/voz.js", "utf8") +
  "\nreturn {arrancar(){vozActiva=true;vozArrancar();}, rec(){return vozRec;}};";
const api = new Function(...Object.keys(ctx), codigo)(...Object.values(ctx));
const res = (t, fin) => { const r = [{transcript: t}]; r.isFinal = fin; return {results: [r]}; };

ls["torre.voz.ver"] = "1";
api.arrancar();
const r = api.rec();
debe("con la casilla pide provisionales", r && r.interimResults === true);
r.onaudiostart && r.onaudiostart();
debe("micrófono abierto a la vista", estado.textContent.includes(JSON.parse(estado.dataset.textos).d_audio));
r.onspeechstart && r.onspeechstart();
debe("voz detectada a la vista", estado.textContent.includes(JSON.parse(estado.dataset.textos).d_habla));
r.onresult(res("Dixie abre", false));
debe("provisional a la vista sin actuar", estado.textContent.includes("Dixie abre") && abiertos === 0);
r.onresult(res("Dixie abre ajustes", true));
debe("el final abre los ajustes", abiertos === 1);
aj.open = true;
r.onresult(res("Dixie abre ajustes", true));
debe("con los ajustes abiertos lo dice y no reabre", abiertos === 1 && estado.textContent.includes(JSON.parse(estado.dataset.textos).ajustes_abiertos));
r.onerror({error: "audio-capture"});
debe("los errores se ven", estado.textContent.includes("audio-capture"));
r.onend();
debe("los reinicios se cuentan", estado.textContent.includes("1"));

ls["torre.voz.ver"] = "0"; aj.open = false;
api.arrancar();
const r2 = api.rec();
debe("sin la casilla no pide provisionales", r2 && r2.interimResults === false);
estado.textContent = "x";
r2.onspeechstart && r2.onspeechstart();
r2.onresult(res("Dixie abre", false));
debe("sin la casilla no muestra eventos ni provisionales", estado.textContent === "x");
process.exit(f ? 1 : 0);
JS
else echo "  (sin node: se salta la simulación)"; fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
