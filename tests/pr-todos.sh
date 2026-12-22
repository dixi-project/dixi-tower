#!/usr/bin/env bash
# Pestaña «PR y CI»: PR abiertos de todos los proyectos que tienen un agente en el panel, para
# atenderlos desde cualquier agente sin ir abriendo uno por uno.
#
# Contrato que fijan estas pruebas (con un `gh` falso):
#   pr.py     lista_todos({agente: worktree}) → (200, {"repos": [...]}). Agrupa los worktrees por
#             repositorio (URL de `origin`, sin `.git` ni mayúsculas; sin remoto, la carpeta común de
#             git) y llama a `gh pr list` una sola vez por repositorio. Cada repo:
#             {repo, agente, prs} o {repo, agente, clave} si su gh falla. repo = «dueño/nombre» de la
#             URL (o el nombre de la carpeta). agente = el primero del grupo por orden alfabético.
#             Cada PR trae lo de lista() más «agente»: el del grupo cuya rama es la del PR, si no el
#             del repo; propio = la rama es de algún agente del grupo. Orden de repos: con algún PR
#             que pide atención primero, luego por nombre. Sin gh → 503 pr_sin_gh.
#   panel     api_pr op "todos": no necesita worktree del agente pedido; usa los worktrees de todos
#             los agentes con estado. Un repo con error trae su «mensaje» traducido.
#   catálogo  pr_ver_este, pr_ver_todos en 5 idiomas.
#   js        botones #pr-ver-este y #pr-ver-todos (aria-pressed), recuerdo en torre.pr.todos,
#             op:'todos'; al elegir un PR de otro repo, el detalle y las acciones van por su agente
#             (dataset.agente); «Pasar al agente» usa prAg, no sel.
#   docs      docs/manual.es.md y docs/manual.md explican «Todos los proyectos».
#
#   tests/pr-todos.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-prt.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC AQUI T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-prt-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
unset DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/bin"
# Tres agentes: dos en el mismo repositorio (o/api, URL con y sin .git) y uno en o/web; un cuarto
# sin remoto (local) cuyo gh falla.
nuevo() { git -C "$T/$1" init -q -b "$2"; [ -n "$3" ] && git -C "$T/$1" remote add origin "$3"; echo "{\"worktree\": \"$T/$1\"}" > "$T/datos/estado/$1.json"; }
mkdir -p "$T/api-a" "$T/api-b" "$T/web" "$T/local"
nuevo api-a agente/uno https://github.com/O/api.git
nuevo api-b agente/dos https://github.com/o/api
nuevo web agente/tres git@github.com:o/web.git
nuevo local agente/cuatro ""
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$(basename "$PWD") $*" >> "$T/llamadas"
case "$(basename "$PWD")" in local) echo "no git remotes found" >&2; exit 1;; esac
case "$1 $2" in
  "pr list")
    case "$(git remote get-url origin)" in
      *api*) cat <<'J'
[{"number": 7, "title": "De dos", "headRefName": "agente/dos", "isDraft": false, "mergeable": "MERGEABLE", "reviewDecision": "", "statusCheckRollup": []},
 {"number": 5, "title": "Ajeno", "headRefName": "fix/y", "isDraft": false, "mergeable": "MERGEABLE", "reviewDecision": "", "statusCheckRollup": []}]
J
      ;;
      *) cat <<'J'
[{"number": 3, "title": "Rojo", "headRefName": "agente/tres", "isDraft": false, "mergeable": "MERGEABLE", "reviewDecision": "",
  "statusCheckRollup": [{"name": "Build", "status": "COMPLETED", "conclusion": "FAILURE"}]}]
J
      ;;
    esac ;;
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
import pr
T = os.environ["T"]
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
raices = {a: os.path.join(T, a) for a in ("api-a", "api-b", "web", "local")}
todos = getattr(pr, "lista_todos", None)
debe("existe pr.lista_todos", callable(todos))
if callable(todos):
    c, r = todos(raices)
    repos = r.get("repos") or []
    debe("200 con 3 repositorios", c == 200 and len(repos) == 3)
    debe("orden: atención (o/web), luego por nombre (local, o/api)", [x.get("repo") for x in repos] == ["o/web", "local", "o/api"])
    l = open(os.path.join(T, "llamadas")).read().splitlines()
    debe("una sola llamada por repositorio", sorted(x.split()[0] for x in l if " pr list " in x) in (["api-a", "local", "web"], ["api-b", "local", "web"]))
    d = {x["repo"]: x for x in repos}
    debe("o/api: agente del repo, el primero (api-a)", d["o/api"].get("agente") == "api-a")
    p = {x["numero"]: x for x in d["o/api"].get("prs", [])}
    debe("PR 7 va por el agente de su rama (api-b) y es propio", p.get(7, {}).get("agente") == "api-b" and p[7]["propio"] is True)
    debe("PR 5 va por el agente del repo y no es propio", p.get(5, {}).get("agente") == "api-a" and p[5]["propio"] is False)
    debe("o/web: PR 3 con atención y su agente", [(x["numero"], x["atencion"], x["agente"]) for x in d["o/web"].get("prs", [])] == [(3, True, "web")])
    debe("local: error sin PR", d["local"].get("clave") == "pr_error" and "prs" not in d["local"] and d["local"].get("agente") == "local")
    debe("vacío → sin repos", todos({}) == (200, {"repos": []}))
    camino = os.environ["PATH"]; os.environ["PATH"] = os.path.join(T, "sin-gh")
    debe("sin gh → 503", todos(raices) == (503, {"clave": "pr_sin_gh"}))
    os.environ["PATH"] = camino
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
c, r = panel.api_pr({"agente": "web", "op": "todos"}, "es")
debe("op todos con los 3 repos", c == 200 and [x["repo"] for x in r.get("repos", [])] == ["o/web", "local", "o/api"])
loc = [x for x in r.get("repos", []) if x["repo"] == "local"]
debe("repo con error trae su mensaje", bool(loc) and loc[0].get("mensaje") == panel.CAT["es"]["pr_error"])
c, r = panel.api_pr({"agente": "no-existe", "op": "todos"}, "es")
debe("op todos sin worktree del agente pedido", c == 200 and len(r.get("repos", [])) == 3)
for i in panel.IDIOMAS:
    debe("claves en " + i, all(panel.CAT[i].get(k) for k in ("pr_ver_este", "pr_ver_todos")))
html = panel.pagina("es")
debe("botones de vista en la pestaña", 'id="pr-ver-este"' in html and 'id="pr-ver-todos"' in html)
js = panel.JS.replace(" ", "")
debe("js pide op:'todos' y recuerda la vista", "op:'todos'" in js and "torre.pr.todos" in js)
debe("js lleva el agente de cada PR", "dataset.agente" in js)
debe("«Pasar al agente» usa prAg", "accion({proyecto:prAg||sel,texto:mensajeFallo(" in js)
sys.exit(1 if f else 0)
PY

echo "3. Manuales"
for m in manual.es manual; do
  if grep -q 'Todos los proyectos\|All projects' "$AQUI/docs/$m.md"; then
    echo "  ok   $m explica «Todos los proyectos»"
  else
    echo "  FAIL $m explica «Todos los proyectos»"; fallos=$((fallos + 1))
  fi
done

if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "$fallos bloque(s) fallaron."; exit 1; fi
