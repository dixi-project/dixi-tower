#!/usr/bin/env bash
# Voz: la escucha de «Dixi» no se queda colgada en silencio.
#
# Caso real (Chrome 158, macOS): el reconocimiento en el equipo detecta voz (speechstart) pero no
# devuelve texto ni termina nunca, ni con stop() ni con abort(); el panel se quedaba para siempre
# en «Escuchando «Dixi»». Y pasarle la pista del micrófono elegido a start() lo abortaba al
# instante, antes de audiostart.
#
# Contrato que fijan estas pruebas:
#   catálogos voz_d_colgada y voz_sin_texto en los 5 idiomas
#   js        vozArrancar vigila la sesión (VOZ_COLGADA ms sin eventos tras detectar voz): la da
#             por colgada, ignora lo que llegue de ella, la aborta y abre otra; lo muestra con
#             vozT.d_colgada si «Mostrar lo que oye» está activa
#             tras VOZ_COLGADAS sesiones colgadas seguidas sin texto muestra vozT.voz_sin_texto
#             siempre (no solo con la casilla); un resultado reinicia la cuenta
#             si una sesión con la pista del micrófono termina con «aborted» antes de audiostart,
#             las siguientes arrancan sin pista (vozSinPista)
#             el micrófono (#aj-mic) se guarda al cambiarlo (evento change), sin esperar a Guardar
#
#   tests/voz-vigilante.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-voz-vig.XXXXXX")"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-voz-vig-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos"
fallos=0

echo "1. Catálogos y código"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
debe("voz_d_colgada y voz_sin_texto en los 5 idiomas",
     all(panel.CAT[i].get("voz_d_colgada") and panel.CAT[i].get("voz_sin_texto") for i in ("es", "en", "pt", "fr", "de")))
js = panel.JS.replace(" ", "")
debe("el micrófono se guarda al cambiarlo", re.search(r"\$\('aj-mic'\)\.addEventListener\('change'", js) is not None)
debe("constantes VOZ_COLGADA y VOZ_COLGADAS", "VOZ_COLGADA=" in js and "VOZ_COLGADAS=" in js)
debe("sin pista tras un aborto inmediato", "vozSinPista" in js)
T = os.environ["T"]
a = panel.JS.index("// ── Voz: escucha."); b = panel.JS.index("function activarEscucha")
i = panel.JS.index("function normalizarVoz"); j = panel.JS.index("// El agente al que ir desde")
open(os.path.join(T, "voz.js"), "w", encoding="utf-8").write(panel.JS[i:a] + panel.JS[a:b])
open(os.path.join(T, "frases.json"), "w", encoding="utf-8").write(json.dumps({x: panel.CAT["es"]["voz_f_" + x] for x in panel.VOZ_ACCIONES}, ensure_ascii=False))
open(os.path.join(T, "textos.json"), "w", encoding="utf-8").write(json.dumps({k[4:]: v for k, v in panel.CAT["es"].items() if k.startswith("voz_") and not k.startswith("voz_f_")}, ensure_ascii=False))
sys.exit(1 if f else 0)
PY

echo "2. Reconocimiento simulado con reloj falso"
if command -v node >/dev/null; then
node - <<'JS' || fallos=$((fallos + 1))
const fs = require("fs"), T = process.env.T;
let f = 0;
const debe = (n, c) => { console.log((c ? "  ok   " : "  FAIL ") + n); if (!c) f++; };
let ahora = 1000000, timers = [];
const reloj = {now: () => ahora};
function setT(fn, ms) { timers.push({t: ahora + (ms || 0), fn, rep: 0}); return timers.length; }
function setI(fn, ms) { timers.push({t: ahora + ms, fn, rep: ms}); return timers.length; }
function clearT(id) { if (timers[id - 1]) timers[id - 1].fn = null; }
function avanza(ms) {
  const fin = ahora + ms;
  for (;;) {
    let s = null, k = -1;
    timers.forEach((x, i) => { if (x.fn && x.t <= fin && (!s || x.t < s.t)) { s = x; k = i; } });
    if (!s) break;
    ahora = s.t; const fn = s.fn;
    if (s.rep) s.t += s.rep; else s.fn = null;
    fn();
  }
  ahora = fin;
}
const ls = {"torre.voz.habla": "0", "torre.voz.ver": "1", "torre.mic": "mic1"};
const estado = {textContent: "", hidden: true, dataset: {
  textos: fs.readFileSync(T + "/textos.json", "utf8"), frases: fs.readFileSync(T + "/frases.json", "utf8")}};
const textos = JSON.parse(estado.dataset.textos);
let recs = [], abiertos = 0;
function Rec() { recs.push(this); this.abortado = false; this.pista = undefined; }
Rec.prototype.start = function (p) { this.pista = p; }; Rec.prototype.abort = function () { this.abortado = true; };
const pista = {stop() {}};
const ctx = {
  localStorage: {getItem: k => (k in ls ? ls[k] : null), setItem: (k, v) => { ls[k] = String(v); }},
  window: {}, document: {documentElement: {dataset: {voz: "es-ES"}}},
  setTimeout: setT, clearTimeout: clearT, setInterval: setI, clearInterval: clearT, Date: reloj,
  Rec, aj: {open: false}, $: id => (id === "voz-estado" ? estado : {click() {}}),
  abrirMic: () => ({then: fn => fn(ls["torre.mic"] ? {getTracks: () => [pista], getAudioTracks: () => [pista]} : null)}),
  idiomaVoz: () => "es-ES", abrirAjustes: () => { abiertos++; }, items: () => [], visibles: () => [], elegir() {},
  sel: null, elegidos: () => [], shProps: {querySelectorAll: () => []}, bEj: null, pEj: null,
};
const codigo = fs.readFileSync(T + "/voz.js", "utf8") + "\nreturn {arrancar(){vozActiva=true;vozArrancar();}};";
const api = new Function(...Object.keys(ctx), codigo)(...Object.values(ctx));
const res = (t, fin) => { const r = [{transcript: t}]; r.isFinal = fin; return {results: [r]}; };

api.arrancar();
let r = recs[recs.length - 1];
debe("arranca con la pista del micrófono elegido", r.pista === pista);
r.onerror({error: "aborted"}); r.onend();
avanza(6000);
r = recs[recs.length - 1];
debe("tras un aborto inmediato, la siguiente arranca sin pista", recs.length === 2 && r.pista === undefined);

r.onaudiostart(); r.onspeechstart();
avanza(60000);
debe("una sesión colgada tras detectar voz se reemplaza", r.abortado && recs.length >= 3);
debe("se ve con «Mostrar lo que oye»", estado.textContent.includes(textos.d_colgada.split("{")[0].trim()));
const vieja = r;
vieja.onresult(res("Dixie abre ajustes", true));
debe("lo que llegue de la sesión colgada se ignora", abiertos === 0);

ls["torre.voz.ver"] = "0";
for (let i = 0; i < 4; i++) { const x = recs[recs.length - 1]; x.onaudiostart(); x.onspeechstart(); avanza(60000); }
debe("tras varias colgadas seguidas avisa aunque la casilla esté apagada", estado.textContent === textos.sin_texto);
const x = recs[recs.length - 1];
x.onaudiostart(); x.onspeechstart(); x.onresult(res("Dixie abre ajustes", true));
debe("un resultado de una sesión viva actúa", abiertos === 1);
process.exit(f ? 1 : 0);
JS
else echo "  (sin node: se salta la simulación)"; fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
