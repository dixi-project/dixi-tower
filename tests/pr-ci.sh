#!/usr/bin/env bash
# Pestaña «PR y CI»: el pull request del agente, sus checks y comentarios, y pasarle el fallo.
#
# Contrato que fijan estas pruebas (con un `gh` falso que devuelve datos fijos):
#   pr.py     estado(raiz) → (200, {"pr": {numero, titulo, estado, borrador, url, conflictos,
#             revision, rama, base, checks:[{nombre, flujo, estado, url, log}], comentarios:[{autor,
#             cuerpo, fecha, tipo, veredicto}]}}) o (200, {"pr": None}) si la rama no tiene PR.
#             Checks agrupados por nombre: fallo si alguno falló, si no en curso, si no ok; estados
#             ok|fallo|curso|cancelado|omitido|neutro; también los StatusContext. `log` solo en
#             fallos de GitHub Actions. Sin gh → 503 {clave: pr_sin_gh}.
#             log_fallo(raiz, url) → (200, {log, recortado}): solo URLs .../actions/runs/N/job/M
#             (si no, 400); pide `gh run view N --job M --log-failed`; deja el texto sin las
#             columnas de trabajo, paso y hora; como mucho LOG_MAX caracteres (los últimos)
#   panel     api_pr(datos, idioma) para POST /api/pr {agente, op: estado|log, url}; errores con
#             mensaje traducido
#   html      cuarta pestaña #pr-pestana y <aside id="pr"> con #pr-t, #pr-checks y #pr-coment;
#             claves pr_* y ch_* en los 5 idiomas
#   js        prMostrar cierra Terminal, Archivos y Cambios, y abrirlas cierra PR;
#             mensajeFallo(plantilla, check, log) (pura) arma el texto para el agente sin pasar de
#             7000 caracteres; «Pasar al agente» lo envía con accion({proyecto, texto})
#
#   tests/pr-ci.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-pr.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T FIX="$AQUI/tests/pr-ci" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-pr-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/bin" "$T/wt"
echo "{\"worktree\": \"$T/wt\"}" > "$T/datos/estado/mi-app.json"
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$T/llamadas"
case "$1 $2" in
  "pr view")
    if [ -n "${GH_SIN_PR:-}" ]; then echo 'no pull requests found for branch "agente/x"' >&2; exit 1; fi
    cat "$FIX/pr.json" ;;
  "run view")
    printf 'Pruebas (ubuntu)\tRun tests\t2026-12-01T10:01:00.1234567Z ============ FAILURES ============\n'
    printf 'Pruebas (ubuntu)\tRun tests\t2026-12-01T10:01:00.2234567Z assert saludar("") == "hola, mundo"\n'
    printf 'Pruebas (ubuntu)\tRun tests\t2026-12-01T10:01:00.3234567Z 1 failed, 4 passed\n' ;;
  *) echo "gh falso: $*" >&2; exit 2 ;;
esac
GH
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"
fallos=0

echo "1. pr.py"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
try:
    import pr
except ImportError:
    print("  FAIL falta el módulo pr.py"); sys.exit(1)
T = os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
c, r = pr.estado(T + "/wt")
p = r.get("pr") or {}
debe("estado responde 200 con el PR", c == 200 and p.get("numero") == 77 and p.get("titulo") == "Saludo con nombre")
debe("estado, url, rama, base, conflictos y revisión", p.get("estado") == "OPEN" and p.get("url", "").endswith("/pull/77")
     and p.get("rama") == "agente/mejorar-saludo" and p.get("base") == "main" and p.get("conflictos") is True
     and p.get("revision") == "CHANGES_REQUESTED" and p.get("borrador") is False)
ch = {x["nombre"]: x for x in p.get("checks", [])}
debe("checks agrupados por nombre (un solo «Pruebas (ubuntu)»)", len(p.get("checks", [])) == 4 and set(ch) == {"Pruebas (ubuntu)", "Lint", "Despliegue", "ci/externo"})
debe("estados: fallo, ok, en curso y el StatusContext con error", ch["Pruebas (ubuntu)"]["estado"] == "fallo" and ch["Lint"]["estado"] == "ok"
     and ch["Despliegue"]["estado"] == "curso" and ch["ci/externo"]["estado"] == "fallo")
debe("el fallo apunta a su job y tiene log; los demás no", ch["Pruebas (ubuntu)"]["url"].endswith("/runs/111/job/222") and ch["Pruebas (ubuntu)"]["log"] is True
     and ch["Lint"]["log"] is False and ch["ci/externo"]["log"] is False)
co = p.get("comentarios", [])
debe("comentarios y revisiones, en orden", [x["autor"] for x in co] == ["ana", "luis"] and co[1]["tipo"] == "revision" and co[1]["veredicto"] == "CHANGES_REQUESTED")
os.environ["GH_SIN_PR"] = "1"
c, r = pr.estado(T + "/wt")
debe("rama sin PR → pr: None", c == 200 and r.get("pr") is None)
del os.environ["GH_SIN_PR"]
c, r = pr.log_fallo(T + "/wt", "https://github.com/ejemplo/mi-app/actions/runs/111/job/222")
debe("log del fallo, sin columnas ni hora", c == 200 and r["log"].splitlines() == ["============ FAILURES ============", 'assert saludar("") == "hola, mundo"', "1 failed, 4 passed"])
debe("pide gh run view 111 --job 222 --log-failed", "run view 111 --job 222 --log-failed" in open(T + "/llamadas").read())
debe("URLs que no son de un job de Actions → 400", all(pr.log_fallo(T + "/wt", u)[0] == 400 for u in
     ("https://ci.ejemplo.com/9", "https://github.com/a/b/actions/runs/1/job/2; rm -rf /", "file:///etc/passwd", "", None)))
debe("LOG_MAX razonable (≤ 6000)", 1000 <= getattr(pr, "LOG_MAX", 0) <= 6000)
os.makedirs(T + "/vacio", exist_ok=True)
os.environ["PATH"] = T + "/vacio"   # sin gh (en los runners de Ubuntu gh vive en /usr/bin)
c, r = pr.estado(T + "/wt")
debe("sin gh → 503 pr_sin_gh", c == 503 and r.get("clave") == "pr_sin_gh")
sys.exit(1 if f else 0)
PY

echo "2. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(panel.JS)
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
api = getattr(panel, "api_pr", lambda d, i: (0, {}))
c, r = api({"agente": "mi-app", "op": "estado"}, "es")
debe("api_pr estado", c == 200 and (r.get("pr") or {}).get("numero") == 77)
c, r = api({"agente": "mi-app", "op": "log", "url": "https://github.com/ejemplo/mi-app/actions/runs/111/job/222"}, "es")
debe("api_pr log", c == 200 and "1 failed" in r.get("log", ""))
c, r = api({"agente": "mi-app", "op": "log", "url": "https://malo"}, "es")
debe("URL mala → 400 con mensaje traducido", c == 400 and r.get("mensaje") == panel.CAT["es"].get("pr_sin_log", "-"))
debe("agente desconocido → 404", api({"agente": "otro", "op": "estado"}, "es")[0] == 404)
debe("op desconocida → 400", api({"agente": "mi-app", "op": "integrar"}, "es")[0] == 400)
CLAVES = ("pr_boton", "pr_pestana_aria", "pr_titulo", "pr_actualizar", "pr_plegar", "pr_ayuda", "pr_cargando", "pr_error",
          "pr_sin_gh", "pr_sin_pr", "pr_abrir", "pr_estado_OPEN", "pr_estado_MERGED", "pr_estado_CLOSED", "pr_borrador",
          "pr_revision_APPROVED", "pr_revision_CHANGES_REQUESTED", "pr_revision_REVIEW_REQUIRED", "pr_conflictos",
          "pr_checks", "pr_sin_checks", "pr_comentarios", "pr_sin_comentarios", "pr_pasar", "pr_pasando", "pr_enviado",
          "pr_sin_log", "pr_mensaje_fallo", "ch_ok", "ch_fallo", "ch_curso", "ch_cancelado", "ch_omitido", "ch_neutro")
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    p = h[h.index('<div class="pestanas">'):]; p = p[:p.index("</div>")]
    ok = ok and 'id="pr-pestana"' in p and 'aria-controls="pr"' in p
    m = re.search(r'<aside id="pr"[^>]*>(.*?)</aside>', h, re.S)
    ok = ok and bool(m) and all(f'id="{x}"' in m.group(1) for x in ("pr-t", "pr-checks", "pr-coment"))
    ok = ok and all(panel.CAT[i].get(k) for k in CLAVES) and "{check}" in panel.CAT[i].get("pr_mensaje_fallo", "") and "{log}" in panel.CAT[i].get("pr_mensaje_fallo", "")
    if not ok:
        print("         | falla en", i); break
debe("pestaña, panel y claves pr_*/ch_* en los 5 idiomas", ok)
js = panel.JS.replace(" ", "")
def cuerpo(nombre):
    i = js.find("function" + nombre + "(")
    return js[i:js.find("\nfunction", i + 5)] if i >= 0 else ""
debe("prMostrar cierra Terminal, Archivos y Cambios", all(x in cuerpo("prMostrar") for x in ("shMostrar(false", "arMostrar(false", "cbMostrar(false")))
debe("abrir Terminal, Archivos o Cambios cierra PR", all("prMostrar(false" in cuerpo(n) for n in ("shMostrar", "arMostrar", "cbMostrar")))
debe("habla con /api/pr con el token del panel", "fetch('/api/pr'" in js)
debe("«Pasar al agente» envía con accion({proyecto:sel,texto:", "accion({proyecto:sel,texto:mensajeFallo(" in js)
sys.exit(1 if f else 0)
PY

echo "3. mensajeFallo (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/m.js" <<'JS'
const js=require('fs').readFileSync(process.argv[2],'utf8');
const i=js.indexOf('function mensajeFallo(');let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
if(i<0){debe('mensajeFallo existe',false);process.exit(1);}
const M=new Function(js.slice(i,js.indexOf('\n  function ',i+10))+';return mensajeFallo;')();
const pl='La CI falló en «{check}»:\n\n{log}\n\nCorrígelo.';
const m=M(pl,'Pruebas','1 failed');
debe('rellena check y log',m==='La CI falló en «Pruebas»:\n\n1 failed\n\nCorrígelo.');
const g=M(pl,'X','L'.repeat(20000));
debe('no pasa de 7000 caracteres y conserva el final del log',g.length<=7000&&g.endsWith('L\n\nCorrígelo.'));
debe('el $ del log no rompe el reemplazo',M(pl,'X','costó $& y $1').includes('costó $& y $1'));
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/m.js" "$T/panel.js" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
