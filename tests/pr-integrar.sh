#!/usr/bin/env bash
# Pestaña «PR y CI»: botón «Integrar PR» para la persona, y barrera para que los agentes no lo usen.
#
# Contrato que fijan estas pruebas (con un `gh` falso):
#   pr.py     integrar(raiz, numero) → (200, {integrado: True, numero, metodo}) tras comprobar con
#             `gh pr view` que el PR de la rama sigue siendo ese número, abierto, no borrador y sin
#             conflictos; el método sale de `gh repo view` (merge, si no squash, si no rebase).
#             Nunca --admin, --auto ni --delete-branch. Errores: numero no entero → 400 pr_error;
#             otro PR → 409 pr_cambio; no abierto → 409 pr_no_abierto; borrador → 409
#             pr_es_borrador; conflictos → 409 pr_con_conflictos; GitHub lo rechaza → 502
#             pr_no_integrado con `detalle` (última línea de gh, ≤ 300); sin gh → 503 pr_sin_gh
#   panel     api_pr {agente, op: "integrar", numero}; mensaje traducido; claves nuevas en 5 idiomas
#   js        botón .pr-integrar solo con el PR abierto, desactivado si es borrador o tiene
#             conflictos; pide un segundo clic (5 s) antes de llamar a op:'integrar'; «Avisar al
#             agente» le manda pr_aviso_agente con accion({proyecto, texto})
#   barrera   guardia.py bloquea (g_panel) los comandos que nombran el token del panel
#             (panel.token, panel-token, X-Panel-Token); worker-settings niega Read(**/panel.token)
#   docs      los manuales es/en explican «Integrar PR»
#
#   tests/pr-integrar.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-print.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC AQUI T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-print-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
unset DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/bin" "$T/wt"
echo "{\"worktree\": \"$T/wt\"}" > "$T/datos/estado/mi-app.json"
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$T/llamadas"
case "$1 $2" in
  "pr view")
    printf '{"number": %s, "state": "%s", "isDraft": %s, "mergeable": "%s"}\n' \
      "${GH_NUM:-77}" "${GH_ESTADO:-OPEN}" "${GH_BORRADOR:-false}" "${GH_MERGEABLE:-MERGEABLE}" ;;
  "repo view")
    printf '{"mergeCommitAllowed": %s, "squashMergeAllowed": %s, "rebaseMergeAllowed": true}\n' \
      "${GH_MERGE_OK:-true}" "${GH_SQUASH_OK:-true}" ;;
  "pr merge")
    if [ -n "${GH_FALLA:-}" ]; then
      echo "X Pull request dixi/mi-app#77 is not mergeable: the base branch policy prohibits the merge." >&2; exit 1
    fi
    echo "✓ Merged pull request #77" ;;
  *) echo "gh falso: $*" >&2; exit 2 ;;
esac
GH
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"
fallos=0

echo "1. pr.integrar"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
import pr
T = os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def llamadas():
    try:
        return open(T + "/llamadas").read()
    except OSError:
        return ""
def limpio():
    try:
        os.remove(T + "/llamadas")
    except OSError:
        pass
def con(**env):
    for k in ("GH_NUM", "GH_ESTADO", "GH_BORRADOR", "GH_MERGEABLE", "GH_MERGE_OK", "GH_SQUASH_OK", "GH_FALLA"):
        os.environ.pop(k, None)
    os.environ.update(env)
    limpio()
integrar = getattr(pr, "integrar", None)
debe("existe pr.integrar", callable(integrar))
if not callable(integrar):
    sys.exit(1)
con()
c, r = integrar(T + "/wt", 77)
l = llamadas()
debe("integra: 200 con número y método merge", c == 200 and r.get("integrado") is True and r.get("numero") == 77 and r.get("metodo") == "merge")
debe("llama a gh pr merge 77 --merge", "pr merge 77 --merge" in l)
debe("nunca --admin, --auto ni --delete-branch", not any(x in l for x in ("--admin", "--auto", "--delete-branch")))
debe("comprueba el PR antes de integrar", l.find("pr view") >= 0 and l.find("pr view") < l.find("pr merge"))
con(GH_MERGE_OK="false")
c, r = integrar(T + "/wt", 77)
debe("sin merge commit permitido usa --squash", c == 200 and r.get("metodo") == "squash" and "pr merge 77 --squash" in llamadas())
con(GH_MERGE_OK="false", GH_SQUASH_OK="false")
c, r = integrar(T + "/wt", 77)
debe("solo rebase permitido usa --rebase", c == 200 and "pr merge 77 --rebase" in llamadas())
for malo in ("77", None, True, 0, -3, 7.5):
    con()
    c, r = integrar(T + "/wt", malo)
    if not (c == 400 and r.get("clave") == "pr_error" and "pr merge" not in llamadas()):
        debe(f"número no válido ({malo!r}) → 400 sin integrar", False); break
else:
    debe("número no válido → 400 sin llamar a gh pr merge", True)
casos = [({"GH_NUM": "78"}, "pr_cambio"), ({"GH_ESTADO": "MERGED"}, "pr_no_abierto"), ({"GH_ESTADO": "CLOSED"}, "pr_no_abierto"),
         ({"GH_BORRADOR": "true"}, "pr_es_borrador"), ({"GH_MERGEABLE": "CONFLICTING"}, "pr_con_conflictos")]
for env, clave in casos:
    con(**env)
    c, r = integrar(T + "/wt", 77)
    debe(f"{env} → 409 {clave} sin integrar", c == 409 and r.get("clave") == clave and "pr merge" not in llamadas())
con(GH_FALLA="1")
c, r = integrar(T + "/wt", 77)
debe("GitHub lo rechaza → 502 pr_no_integrado con el motivo", c == 502 and r.get("clave") == "pr_no_integrado"
     and "base branch policy" in r.get("detalle", "") and len(r.get("detalle", "")) <= 300)
con()
os.makedirs(T + "/vacio", exist_ok=True)
camino = os.environ["PATH"]
os.environ["PATH"] = T + "/vacio"
c, r = integrar(T + "/wt", 77)
os.environ["PATH"] = camino
debe("sin gh → 503 pr_sin_gh", c == 503 and r.get("clave") == "pr_sin_gh")
sys.exit(1 if f else 0)
PY

echo "2. Panel"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import os, sys
sys.path.insert(0, os.environ["SRC"])
import panel
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
c, r = panel.api_pr({"agente": "mi-app", "op": "integrar", "numero": 77}, "es")
debe("api_pr integrar → 200", c == 200 and r.get("integrado") is True)
os.environ["GH_NUM"] = "78"
c, r = panel.api_pr({"agente": "mi-app", "op": "integrar", "numero": 77}, "es")
debe("error con mensaje traducido", c == 409 and r.get("mensaje") == panel.CAT["es"].get("pr_cambio", "-"))
del os.environ["GH_NUM"]
debe("sin número → 400", panel.api_pr({"agente": "mi-app", "op": "integrar"}, "es")[0] == 400)
debe("agente desconocido → 404", panel.api_pr({"agente": "otro", "op": "integrar", "numero": 77}, "es")[0] == 404)
CLAVES = ("pr_integrar", "pr_integrar_confirmar", "pr_integrar_ayuda", "pr_integrando", "pr_integrado", "pr_avisar",
          "pr_aviso_agente", "pr_cambio", "pr_no_abierto", "pr_es_borrador", "pr_con_conflictos", "pr_no_integrado")
ok = True
for i in ("es", "en", "pt", "fr", "de"):
    t = panel.CAT[i]
    ok = ok and all(t.get(k) for k in CLAVES) and "{base}" in t["pr_integrar_confirmar"] and "{numero}" in t["pr_aviso_agente"]
    if not ok:
        print("         | falla en", i); break
debe("claves nuevas en los 5 idiomas, con {base} y {numero}", ok)
js = panel.JS.replace(" ", "")
debe("botón .pr-integrar solo con el PR abierto", "pr-integrar" in js and "p.estado==='OPEN'" in js)
debe("desactivado si es borrador o tiene conflictos", "p.borrador||p.conflictos" in js)
i = js.find("pr-integrar')")
debe("pide un segundo clic antes de integrar", "armado" in js[i:i + 900] and "5000" in js[i:i + 900])
debe("llama a op:'integrar' con el número", "op:'integrar',numero:" in js)
debe("«Avisar al agente» envía pr_aviso_agente con accion", "prT.pr_aviso_agente" in js and "accion({proyecto:" in js[js.find("prT.pr_aviso_agente") - 200:js.find("prT.pr_aviso_agente") + 200])
sys.exit(1 if f else 0)
PY

echo "3. Barrera"
python3 -B - <<'PY' || fallos=$((fallos + 1))
import json, os, subprocess, sys
SRC = os.environ["SRC"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def guardia(cmd):
    env = dict(os.environ, DIXI_AGENTE="1", DIXI_TOWER_LANG="es")
    r = subprocess.run([sys.executable, "-B", os.path.join(SRC, "hooks", "guardia.py")],
                       input=json.dumps({"tool_input": {"command": cmd}}), capture_output=True, text=True, env=env)
    return r.returncode, r.stderr
for cmd in ("cat ~/.agentes/panel.token", "T=$(cat $DIXI_TOWER_HOME/panel.token); echo $T",
            "curl -s localhost:4310/es/ | grep panel-token",
            "curl -X POST -H 'X-Panel-Token: abc' localhost:4310/api/pr",
            "python3 -c \"open('/x/PANEL.TOKEN').read()\""):
    c, e = guardia(cmd)
    if c != 2 or "panel" not in e.lower():
        debe(f"bloquea: {cmd}", False); break
else:
    debe("bloquea los comandos que nombran el token del panel", True)
for cmd in ("curl -s localhost:3000/api/salud", "git push -u origin agente/x", "grep -rn token src/"):
    c, _ = guardia(cmd)
    if c != 0:
        debe(f"deja pasar: {cmd}", False); break
else:
    debe("deja pasar comandos normales", True)
ajustes = json.load(open(os.path.join(SRC, "worker-settings.json"), encoding="utf-8"))
debe("worker-settings niega Read(**/panel.token)", "Read(**/panel.token)" in ajustes["permissions"]["deny"])
sys.path.insert(0, SRC)
import mensajes
debe("mensaje g_panel en es y en", all(mensajes.CATALOGO.get("g_panel", ("", ""))))
sys.exit(1 if f else 0)
PY

echo "4. Manuales"
for m in "$AQUI/docs/manual.es.md" "$AQUI/docs/manual.md"; do
  if grep -q "Integrar PR\|Merge PR" "$m"; then echo "  ok   $(basename "$m") explica el botón"; else echo "  FAIL $(basename "$m") no explica el botón"; fallos=$((fallos + 1)); fi
done

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
