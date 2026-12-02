#!/usr/bin/env bash
# Pestaña «Cambios»: lo que el agente cambió frente a la rama base, solo lectura.
#
# Contrato que fijan estas pruebas:
#   cambios.py   resumen(raiz) → (200, {rama, base, commits:[{h, s}], archivos:[{ruta, estado,
#                mas, menos, pendiente, binario}], recortado}). Base: merge-base de HEAD con
#                origin/HEAD, origin/main, origin/master, main o master (el primero que exista).
#                Archivos: diff del árbol de trabajo frente a la base (sin detectar renombres) más
#                los no versionados (estado A); `pendiente` si aún no tiene commit.
#                diff(raiz, ruta) → (200, {ruta, texto, binario, recortado}); los no versionados
#                salen como archivo nuevo; rutas absolutas, con «..» o con NUL → 400 {clave}
#   panel        api_cambios(datos, idioma) para POST /api/cambios {agente, op: resumen|diff,
#                ruta}: agente con estado y worktree; op desconocida → 400; errores con mensaje
#                traducido (cb_error)
#   html         tercera pestaña #cb-pestana en el panel lateral y <aside id="cambios"> con
#                #cb-t, #cb-lista y #cb-diff; claves cb_* en los 5 idiomas
#   js           cbMostrar abre Cambios y cierra Terminal y Archivos; abrir Terminal o Archivos
#                cierra Cambios; pintarDiff(texto) (pura) escapa el HTML y marca + − @@
#
#   tests/cambios.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-cambios.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-cambios-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado"
fallos=0
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }

# Repositorio con «origin»: main con tres archivos; la rama del agente cambia y borra cosas.
g init -q --bare "$T/origen.git"
g clone -q "$T/origen.git" "$T/semilla" 2>/dev/null
( cd "$T/semilla" && printf 'uno\ndos\ntres\n' > a.txt && echo borrar > b.txt && echo queda > c.txt \
  && g add . && g commit -q -m base && g push -q origin HEAD:main )
g clone -q "$T/origen.git" "$T/wt"
( cd "$T/wt" && g checkout -q -b agente/prueba \
  && printf 'uno\nDOS\ntres\ncuatro\n' > a.txt && g rm -q b.txt && g commit -q -am "cambia a y borra b" \
  && echo 'queda y cambia <b>' > c.txt \
  && printf 'nuevo\narchivo\n' > nuevo.txt \
  && printf '\x00\x01\x02binario' > img.bin )
echo "{\"worktree\": \"$T/wt\"}" > "$T/datos/estado/mi-app.json"

echo "1. cambios.py"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
try:
    import cambios
except ImportError:
    print("  FAIL falta el módulo cambios.py"); sys.exit(1)
T = os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
codigo, r = cambios.resumen(T + "/wt")
debe("resumen responde 200", codigo == 200)
debe("rama del agente y base", r.get("rama") == "agente/prueba" and r.get("base") in ("origin/HEAD", "origin/main"))
debe("un commit en su rama", [c["s"] for c in r.get("commits", [])] == ["cambia a y borra b"])
a = {x["ruta"]: x for x in r.get("archivos", [])}
debe("archivos: a M, b D, c M, nuevo A, img A", {k: v["estado"] for k, v in a.items()} == {"a.txt": "M", "b.txt": "D", "c.txt": "M", "nuevo.txt": "A", "img.bin": "A"} or print("         |", a))
debe("líneas: a +2 −1, b −1, nuevo +2", a.get("a.txt", {}).get("mas") == 2 and a.get("a.txt", {}).get("menos") == 1
     and a.get("b.txt", {}).get("menos") == 1 and a.get("nuevo.txt", {}).get("mas") == 2)
debe("pendiente: c, nuevo e img sí; a y b ya tienen commit",
     a["c.txt"]["pendiente"] and a["nuevo.txt"]["pendiente"] and a["img.bin"]["pendiente"]
     and not a["a.txt"]["pendiente"] and not a["b.txt"]["pendiente"])
debe("img.bin es binario", a["img.bin"]["binario"] is True and a["a.txt"]["binario"] is False)
codigo, d = cambios.diff(T + "/wt", "a.txt")
debe("diff de a.txt", codigo == 200 and "-dos" in d["texto"] and "+DOS" in d["texto"] and "+cuatro" in d["texto"])
codigo, d = cambios.diff(T + "/wt", "nuevo.txt")
debe("diff de un archivo nuevo sin versionar", codigo == 200 and "+nuevo" in d["texto"] and "+archivo" in d["texto"])
codigo, d = cambios.diff(T + "/wt", "b.txt")
debe("diff de un archivo borrado", codigo == 200 and "-borrar" in d["texto"])
codigo, d = cambios.diff(T + "/wt", "img.bin")
debe("binario sin diff de texto", codigo == 200 and d["binario"] is True)
debe("rutas peligrosas → 400", all(cambios.diff(T + "/wt", p)[0] == 400 for p in ("../x", "/etc/passwd", "a/../../x", "a\x00b", "")))
open(T + "/wt/grande.txt", "w").write("x\n" * 300000)
codigo, d = cambios.diff(T + "/wt", "grande.txt")
debe("diff enorme se recorta", codigo == 200 and d["recortado"] is True and len(d["texto"]) <= cambios.MAX_DIFF)
os.remove(T + "/wt/grande.txt")
codigo, r = cambios.resumen(T + "/no-existe")
debe("carpeta que no es repositorio → error con clave", codigo >= 400 and r.get("clave") == "cb_error")
sys.exit(1 if f else 0)
PY

echo "2. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import html, os, re, sys
sys.path.insert(0, os.environ["SRC"])
import panel
open(os.path.join(os.environ["T"], "panel.js"), "w", encoding="utf-8").write(panel.JS)
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
api = getattr(panel, "api_cambios", lambda d, i: (0, {}))
c, r = api({"agente": "mi-app", "op": "resumen"}, "es")
debe("api_cambios resumen", c == 200 and r.get("rama") == "agente/prueba")
c, r = api({"agente": "mi-app", "op": "diff", "ruta": "a.txt"}, "es")
debe("api_cambios diff", c == 200 and "+DOS" in r.get("texto", ""))
c, r = api({"agente": "mi-app", "op": "diff", "ruta": "../x"}, "es")
debe("ruta peligrosa → 400 con mensaje traducido", c == 400 and r.get("mensaje") == panel.CAT["es"].get("cb_error", "-"))
debe("agente desconocido → 404", api({"agente": "otro", "op": "resumen"}, "es")[0] == 404)
debe("op desconocida → 400", api({"agente": "mi-app", "op": "borrar"}, "es")[0] == 400)
CLAVES = ("cb_boton", "cb_pestana_aria", "cb_titulo", "cb_actualizar", "cb_plegar", "cb_ayuda", "cb_base",
          "cb_commits", "cb_sin_commits", "cb_lista", "cb_sin_cambios", "cb_cargando", "cb_error",
          "cb_recortado", "cb_binario", "cb_pendiente")
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    h = panel.pagina(i)
    p = h[h.index('<div class="pestanas">'):]; p = p[:p.index("</div>")]
    ok = ok and 'id="cb-pestana"' in p and 'aria-controls="cambios"' in p
    m = re.search(r'<aside id="cambios"[^>]*>(.*?)</aside>', h, re.S)
    ok = ok and bool(m) and all(f'id="{x}"' in m.group(1) for x in ("cb-t", "cb-lista", "cb-diff"))
    ok = ok and all(panel.CAT[i].get(k) for k in CLAVES)
debe("pestaña, panel y claves cb_* en los 5 idiomas", ok)
js = panel.JS.replace(" ", "")
def cuerpo(nombre):
    i = js.find("function" + nombre + "(")
    return js[i:js.find("\nfunction", i + 5)] if i >= 0 else ""
debe("cbMostrar cierra Terminal y Archivos", "shMostrar(false" in cuerpo("cbMostrar") and "arMostrar(false" in cuerpo("cbMostrar"))
debe("abrir Terminal o Archivos cierra Cambios", "cbMostrar(false" in cuerpo("shMostrar") and "cbMostrar(false" in cuerpo("arMostrar"))
debe("habla con /api/cambios con el token del panel", "fetch('/api/cambios'" in js and "'X-Panel-Token':token" in js)
sys.exit(1 if f else 0)
PY

echo "3. pintarDiff (Node)"
if ! command -v node >/dev/null 2>&1; then
  echo "  (omitido: falta node)"
else
cat > "$T/pd.js" <<'JS'
const js=require('fs').readFileSync(process.argv[2],'utf8');
const i=js.indexOf('function pintarDiff(');let f=0;const debe=(n,c)=>{console.log((c?'  ok   ':'  FAIL ')+n);f+=c?0:1;};
if(i<0){debe('pintarDiff existe',false);process.exit(1);}
const fin=js.indexOf('\n  function ',i+10);
const P=new Function(js.slice(i,fin)+';return pintarDiff;')();
const h=P('diff --git a/x b/x\n@@ -1 +1 @@\n-<b>viejo</b>\n+nuevo & más\n contexto');
debe('marca la cabecera @@',/class="cb-hunk"[^>]*>@@ -1 \+1 @@/.test(h));
debe('marca lo quitado y escapa el HTML',h.includes('class="cb-menos"')&&h.includes('-&lt;b&gt;viejo&lt;/b&gt;')&&!h.includes('<b>viejo'));
debe('marca lo añadido y escapa &',h.includes('class="cb-mas"')&&h.includes('+nuevo &amp; más'));
debe('el contexto va sin marca',h.includes(' contexto')&&!/class="cb-(mas|menos)"[^>]*> contexto/.test(h));
console.log(f?`\n${f} fallos.`:'');process.exit(f?1:0);
JS
node "$T/pd.js" "$T/panel.js" || fallos=$((fallos + 1))
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
