#!/usr/bin/env bash
# Pestaña «Archivos»: árbol del worktree del agente, visor y editor.
#
# Contrato que fijan estas pruebas:
#   archivos.py  resolver(raiz, rel) → ruta real dentro de raiz o None (ni «..», ni absolutas
#                que salgan, ni enlaces que apunten fuera).
#                listar(raiz, rel) → (200, {ruta, entradas:[{n, dir, oculto, tam}]}) con ocultos,
#                carpetas primero y orden sin mayúsculas.
#                leer(raiz, rel) → (200, {tipo, ...}); tipo texto (contenido, mtime, lenguaje,
#                editable) | imagen | pdf | binario | grande.
#                crudo(raiz, rel) → (200, bytes, mime) solo para imagen y pdf.
#                guardar(raiz, rel, texto, mtime) → (200, {mtime}) | 409 si el archivo cambió |
#                403 fuera de la raíz | 404 si no existe | 415 si no es texto. Conserva permisos.
#                Los errores llevan la clave del catálogo (ar_*).
#   http         POST /api/archivos con el token del panel {agente, op, ruta, texto?, mtime?};
#                sin token 403; op crudo devuelve los bytes con su tipo y nosniff.
#   html         en #lateral un botón #ar-pestana (aria-controls=archivos), un <aside id=archivos
#                aria-labelledby=ar-t> con #ar-arbol (role=tree) y un <dialog id=visor>.
#   js           resaltar(texto, lenguaje) pura, entre `function resaltar(` y `// ── Archivos: árbol`:
#                escapa el HTML y marca palabras clave (k), cadenas (s), comentarios (c) y números (n).
#   claves       ar_* en los 5 idiomas.
#
#   tests/archivos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-archivos.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-archivos-$$" DIXI_TOWER_NOTIFY=0 \
       DIXI_TOWER_COLA=0 DIXI_TOWER_AUTO=0 DIXI_TOWER_WATCHDOG=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
PANEL_PID=""
# Servidor tmux propio (TMUX_TMPDIR, en una ruta corta por el límite de sockets de macOS): las
# ventanas heredan el entorno del servidor, y con el del usuario correrían su `claude` real.
TM_DIR="$(mktemp -d /tmp/dtt.XXXXXX)"; export TMUX_TMPDIR="$TM_DIR"; unset TMUX TMUX_PANE
trap '[ -n "$PANEL_PID" ] && kill "$PANEL_PID" 2>/dev/null; tmux kill-server 2>/dev/null; rm -rf "$T" "$TM_DIR"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/wt/src/sub" "$T/wt/.oculta" "$T/fuera"
fallos=0

# Worktree de ejemplo
printf 'def f():\n    return 1\n' > "$T/wt/src/app.py"
printf 'SECRETO=ejemplo\n' > "$T/wt/.env"
printf 'x' > "$T/wt/.oculta/a.txt"
printf 'B' > "$T/wt/B.md"; printf 'a' > "$T/wt/a.md"
printf '%%PDF-1.4\n%%fin\n' > "$T/wt/doc.pdf"
printf '\x89PNG\r\n\x1a\n0000' > "$T/wt/img.png"
printf 'ab\x00cd' > "$T/wt/datos.bin"
python3 -c "open('$T/wt/grande.txt','w').write('x'*(2*1024*1024))"
printf 'privado' > "$T/fuera/secreto.txt"
ln -s "$T/fuera/secreto.txt" "$T/wt/enlace.txt"
ln -s "$T/fuera" "$T/wt/enlace-dir"
chmod 755 "$T/wt/src/app.py"
printf '{"proyecto":"p","worktree":"%s","base":"main"}' "$T/wt" > "$T/datos/estado/p.json"

echo "1. archivos.py"
(cd "$SRC" && python3 -B - <<'PY') || fallos=$((fallos + 1))
import os, stat, sys
import archivos as A
T = os.environ["T"]; W = f"{T}/wt"
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1

debe("resolver dentro", A.resolver(W, "src/app.py") == f"{W}/src/app.py" and A.resolver(W, "") == W)
debe("resolver rechaza «..», absolutas fuera, enlaces fuera y NUL",
     all(A.resolver(W, r) is None for r in ("../fuera/secreto.txt", "src/../../fuera", f"{T}/fuera/secreto.txt",
                                            "enlace.txt", "enlace-dir/secreto.txt", "a\x00b", None, 5)))
c, d = A.listar(W, "")
nombres = [e["n"] for e in d["entradas"]]
debe("listar incluye ocultos", c == 200 and ".env" in nombres and ".oculta" in nombres)
dirs = [e["n"] for e in d["entradas"] if e["dir"]]
debe("carpetas primero y orden sin mayúsculas", nombres[:len(dirs)] == dirs and nombres.index("a.md") < nombres.index("B.md"))
debe("marca ocultos", next(e for e in d["entradas"] if e["n"] == ".env")["oculto"] is True)
debe("listar fuera de la raíz: 403", A.listar(W, "../fuera")[0] == 403 and A.listar(W, "enlace-dir")[0] == 403)
c, d = A.leer(W, "src/app.py")
debe("leer texto: contenido, lenguaje, mtime y editable", c == 200 and d["tipo"] == "texto" and d["contenido"].startswith("def f")
     and d["lenguaje"] == "python" and d["mtime"] and d["editable"] is True)
debe("leer tipos: pdf, imagen, binario y grande",
     A.leer(W, "doc.pdf")[1]["tipo"] == "pdf" and A.leer(W, "img.png")[1]["tipo"] == "imagen"
     and A.leer(W, "datos.bin")[1]["tipo"] == "binario" and A.leer(W, "grande.txt")[1]["tipo"] == "grande")
debe("leer un oculto (lo pidió el dueño)", A.leer(W, ".env")[1].get("contenido") == "SECRETO=ejemplo\n")
debe("leer fuera: 403", A.leer(W, "enlace.txt")[0] == 403)
c, datos, mime = A.crudo(W, "doc.pdf")
debe("crudo pdf", c == 200 and datos.startswith(b"%PDF") and mime == "application/pdf")
debe("crudo imagen", A.crudo(W, "img.png")[2] == "image/png")
debe("crudo de texto o binario: 415", A.crudo(W, "src/app.py")[0] == 415 and A.crudo(W, "datos.bin")[0] == 415)
m = A.leer(W, "src/app.py")[1]["mtime"]
c, d = A.guardar(W, "src/app.py", "def g():\n    return 2\n", m)
debe("guardar", c == 200 and open(f"{W}/src/app.py").read().startswith("def g") and d["mtime"] != m)
debe("guardar conserva permisos", stat.S_IMODE(os.stat(f"{W}/src/app.py").st_mode) == 0o755)
c, d = A.guardar(W, "src/app.py", "otra", m)
debe("guardar con mtime viejo: 409 y no escribe", c == 409 and open(f"{W}/src/app.py").read().startswith("def g")
     and d.get("clave") == "ar_cambiado")
debe("guardar fuera: 403", A.guardar(W, "enlace.txt", "x", "1")[0] == 403 and open(f"{T}/fuera/secreto.txt").read() == "privado")
debe("guardar inexistente: 404", A.guardar(W, "nuevo.txt", "x", "1")[0] == 404 and not os.path.exists(f"{W}/nuevo.txt"))
debe("guardar pdf o binario: 415", A.guardar(W, "doc.pdf", "x", A.leer(W, "doc.pdf")[1].get("mtime", "1"))[0] == 415
     and A.guardar(W, "datos.bin", "x", "1")[0] == 415)
debe("guardar demasiado grande: 413", A.guardar(W, "a.md", "x" * (A.MAX_TEXTO + 1), A.leer(W, "a.md")[1]["mtime"])[0] == 413)
debe("no quedan temporales", not [n for n in os.listdir(f"{W}/src") if n.startswith(".")])
sys.exit(1 if f else 0)
PY

echo "2. HTTP"
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
python3 -B "$SRC/panel.py" "$P" >"$T/panel.log" 2>&1 &
PANEL_PID=$!
for _ in $(seq 1 50); do [ -s "$T/datos/panel.token" ] && curl -fs "http://127.0.0.1:$P/api/salud" >/dev/null 2>&1 && break; sleep 0.2; done
python3 -B - "$P" "$(cat "$T/datos/panel.token" 2>/dev/null)" <<'PY' || fallos=$((fallos + 1))
import http.client, json, sys
P, TK = sys.argv[1], sys.argv[2]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def post(datos, token=TK):
    c = http.client.HTTPConnection("127.0.0.1", int(P), timeout=8)
    cab = {"Origin": f"http://127.0.0.1:{P}", "Content-Type": "application/json", "X-Idioma": "es"}
    if token:
        cab["X-Panel-Token"] = token
    c.request("POST", "/api/archivos", json.dumps(datos), cab)
    r = c.getresponse()
    return r.status, r.getheader("Content-Type", ""), r.getheader("X-Content-Type-Options", ""), r.read()
s, *_ = post({"agente": "p", "op": "listar", "ruta": ""}, token=None)
debe("sin token: 403", s == 403)
s, tipo, _, cuerpo = post({"agente": "p", "op": "listar", "ruta": ""})
debe("listar con token", s == 200 and "json" in tipo and ".env" in cuerpo.decode())
s, tipo, ns, cuerpo = post({"agente": "p", "op": "crudo", "ruta": "doc.pdf"})
debe("crudo devuelve los bytes, su tipo y nosniff", s == 200 and tipo == "application/pdf" and ns == "nosniff" and cuerpo.startswith(b"%PDF"))
debe("agente desconocido: 404", post({"agente": "otro", "op": "listar", "ruta": ""})[0] == 404)
s, _, _, cuerpo = post({"agente": "p", "op": "leer", "ruta": "../fuera/secreto.txt"})
debe("fuera del worktree: 403 sin el contenido", s == 403 and b"privado" not in cuerpo)
d = json.loads(post({"agente": "p", "op": "leer", "ruta": "a.md"})[3])
s, *_ = post({"agente": "p", "op": "guardar", "ruta": "a.md", "texto": "hola", "mtime": d["mtime"]})
debe("guardar por HTTP", s == 200)
debe("op desconocida: 400", post({"agente": "p", "op": "borrar", "ruta": "a.md"})[0] == 400)
sys.exit(1 if f else 0)
PY
[ "$(cat "$T/wt/a.md")" = "hola" ] && echo "  ok   el archivo quedó guardado" || { echo "  FAIL el archivo quedó guardado"; fallos=$((fallos + 1)); }

echo "3. HTML, claves y JS"
(cd "$SRC" && python3 -B - <<'PY') || fallos=$((fallos + 1))
import os, re, sys
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
CLAVES = ("ar_boton", "ar_titulo", "ar_actualizar", "ar_plegar", "ar_arbol", "ar_vacia", "ar_cargando", "ar_guardar",
          "ar_guardado", "ar_cerrar", "ar_descartar", "ar_solo_lectura", "ar_binario", "ar_grande", "ar_cambiado",
          "ar_fuera", "ar_no_existe", "ar_no_texto", "ar_demasiado", "ar_error", "ar_sin_cambios", "ar_ayuda")
debe("claves ar_* en los 5 idiomas", all(panel.CAT[i].get(k) for i in ("es", "en", "pt", "fr", "de") for k in CLAVES))
for i in ("es", "en"):
    h = panel.pagina(i)
    lat = h[h.index('<div id="lateral"'):]
    ok = (re.search(r'<button[^>]*id="ar-pestana"[^>]*aria-controls="archivos"', lat)
          and re.search(r'<aside id="archivos"[^>]*aria-labelledby="ar-t"', lat)
          and re.search(r'id="ar-arbol"[^>]*role="tree"', lat) and '<dialog id="visor"' in h)
    debe(f"[{i}] pestaña, panel y visor", bool(ok))
js = panel.JS
debe("bloque puro del resaltador", "function resaltar(" in js and "// ── Archivos: árbol" in js
     and js.index("function resaltar(") < js.index("// ── Archivos: árbol"))
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(js)
sys.exit(1 if f else 0)
PY

if command -v node >/dev/null 2>&1; then
cat > "$T/res.js" <<'JS'
const js=require('fs').readFileSync(process.argv[2],'utf8');
const a=js.indexOf('function resaltar('),b=js.indexOf('// ── Archivos: árbol');
const resaltar=new Function(js.slice(a,b)+';return resaltar;')();
let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
let r=resaltar('def f(): # nota\n    return "<b>" + 42','python');
debe('python: palabra clave, comentario, cadena y número',r.includes('<span class="k">def</span>')&&r.includes('<span class="c"># nota</span>')
  &&r.includes('<span class="s">"&lt;b&gt;"</span>')&&r.includes('<span class="n">42</span>'));
debe('escapa el HTML fuera de los tokens',resaltar('a < b && c','python').includes('a &lt; b &amp;&amp; c'));
r=resaltar('const x = 1; // fin\n/* bloque */','javascript');
debe('javascript: const, // y /* */',r.includes('<span class="k">const</span>')&&r.includes('<span class="c">// fin</span>')&&r.includes('<span class="c">/* bloque */</span>'));
debe('sin lenguaje: solo escapa',resaltar('<def>','')==='&lt;def&gt;');
debe('una palabra clave dentro de otra no se marca',!resaltar('define','python').includes('class="k"'));
debe('conserva el texto',resaltar('x = "a" # b\n','python').replace(/<[^>]+>/g,'').replace(/&quot;/g,'"')==='x = "a" # b\n');
process.exit(f?1:0);
JS
node "$T/res.js" "$T/panel.js" || fallos=$((fallos + 1))
else
  echo "  (omitido: falta node)"
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
