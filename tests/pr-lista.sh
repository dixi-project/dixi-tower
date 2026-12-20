#!/usr/bin/env bash
# Pestaña «PR y CI»: lista de todos los PR abiertos del repositorio, primero los que piden atención,
# para atenderlos desde un solo agente sin depender de la rama de su worktree.
#
# Contrato que fijan estas pruebas (con un `gh` falso):
#   pr.py     lista(raiz) → (200, {"prs": [...]}) con `gh pr list --state open --limit 30 --json
#             number,title,headRefName,isDraft,mergeable,reviewDecision,statusCheckRollup`. Cada PR:
#             {numero, titulo, rama, borrador, conflictos, revision, checks: {fallo, curso, ok},
#             atencion, propio}. atencion = checks en rojo, conflictos o cambios pedidos; propio = su
#             rama es la del worktree. Orden: atención primero, luego el propio, luego el número más
#             alto. Sin gh → 503 pr_sin_gh; gh falla → 502 pr_error.
#             estado(raiz, numero) → `gh pr view <numero> --json …`; sin número, el de la rama (como
#             antes). Número no entero o < 1 → 400 pr_error.
#             integrar(raiz, numero) comprueba con `gh pr view <numero>` (no el de la rama), así que
#             integra cualquier PR abierto de la lista.
#   panel     api_pr op "lista"; op "estado" con "numero".
#   catálogo  claves pr_abiertos ({n}), pr_propio, pr_atencion, pr_sin_abiertos en 5 idiomas.
#   js        #pr-lista con un botón .pr-item por PR; op:'lista'; el elegido viaja en op:'estado'.
#   docs      docs/manual.es.md y docs/manual.md explican la lista de PR abiertos.
#
#   tests/pr-lista.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-prl.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC AQUI T HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-prl-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
unset DIXI_AGENTE DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/bin" "$T/wt"
git -C "$T/wt" init -q -b agente/open-1
echo "{\"worktree\": \"$T/wt\"}" > "$T/datos/estado/mi-app.json"
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$T/llamadas"
[ -n "${GH_FALLA:-}" ] && { echo "HTTP 401" >&2; exit 1; }
case "$1 $2" in
  "pr list")
    cat <<'J'
[{"number": 191, "title": "Handoff", "headRefName": "agente/cierre-1", "isDraft": false, "mergeable": "MERGEABLE",
  "reviewDecision": "", "statusCheckRollup": [{"name": "Gate", "status": "COMPLETED", "conclusion": "FAILURE"},
  {"name": "Build", "status": "COMPLETED", "conclusion": "SUCCESS"}]},
 {"number": 195, "title": "Nuevo endpoint", "headRefName": "agente/otra-2", "isDraft": false, "mergeable": "MERGEABLE",
  "reviewDecision": "APPROVED", "statusCheckRollup": [{"name": "Build", "status": "IN_PROGRESS", "conclusion": ""}]},
 {"number": 190, "title": "Rama del agente", "headRefName": "agente/open-1", "isDraft": true, "mergeable": "MERGEABLE",
  "reviewDecision": "", "statusCheckRollup": [{"name": "Build", "status": "COMPLETED", "conclusion": "SUCCESS"}]},
 {"number": 188, "title": "Con conflictos", "headRefName": "fix/x", "isDraft": false, "mergeable": "CONFLICTING",
  "reviewDecision": "CHANGES_REQUESTED", "statusCheckRollup": []}]
J
    ;;
  "pr view")
    n="${3:-190}"; case "$n" in --*) n=190;; esac
    printf '{"number": %s, "title": "PR %s", "state": "OPEN", "url": "https://github.com/o/r/pull/%s", "isDraft": false, "mergeable": "MERGEABLE", "reviewDecision": "", "headRefName": "x", "baseRefName": "main", "statusCheckRollup": [], "comments": [], "reviews": []}\n' "$n" "$n" "$n" ;;
  "repo view") echo '{"mergeCommitAllowed": true, "squashMergeAllowed": true, "rebaseMergeAllowed": true}' ;;
  "pr merge") echo "✓ Merged" ;;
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
T = os.environ["T"]; W = os.path.join(T, "wt")
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
def llamadas():
    try:
        return open(os.path.join(T, "llamadas")).read().splitlines()
    finally:
        try: os.remove(os.path.join(T, "llamadas"))
        except OSError: pass
lista = getattr(pr, "lista", None)
debe("existe pr.lista", callable(lista))
if callable(lista):
    c, r = lista(W)
    prs = r.get("prs") or []
    debe("200 con los 4 PR", c == 200 and len(prs) == 4)
    debe("orden: atención (191, 188), propio (190), resto (195)", [p.get("numero") for p in prs] == [191, 188, 190, 195])
    debe("gh pr list con sus campos", llamadas()[-1:] == ["pr list --state open --limit 30 --json number,title,headRefName,isDraft,mergeable,reviewDecision,statusCheckRollup"])
    p = {x["numero"]: x for x in prs}
    debe("191: check rojo → atención", p[191]["atencion"] is True and p[191]["checks"] == {"fallo": 1, "curso": 0, "ok": 1})
    debe("188: conflictos y cambios pedidos", p[188]["atencion"] is True and p[188]["conflictos"] is True and p[188]["revision"] == "CHANGES_REQUESTED")
    debe("190: propio, borrador, sin atención", p[190]["propio"] is True and p[190]["borrador"] is True and p[190]["atencion"] is False)
    debe("195: en curso, ajeno", p[195]["checks"]["curso"] == 1 and p[195]["propio"] is False and p[195]["rama"] == "agente/otra-2")
    debe("campos de cada PR", set(p[195]) >= {"numero", "titulo", "rama", "borrador", "conflictos", "revision", "checks", "atencion", "propio"})
    os.environ["GH_FALLA"] = "1"
    debe("gh falla → 502", lista(W) == (502, {"clave": "pr_error"}))
    del os.environ["GH_FALLA"]
    camino = os.environ["PATH"]; os.environ["PATH"] = os.path.join(T, "sin-gh")
    debe("sin gh → 503", lista(W) == (503, {"clave": "pr_sin_gh"}))
    os.environ["PATH"] = camino
llamadas()
c, r = pr.estado(W, 191)
debe("estado de un PR por número", c == 200 and (r.get("pr") or {}).get("numero") == 191)
debe("gh pr view 191", any(l.startswith("pr view 191 --json") for l in llamadas()))
c, r = pr.estado(W)
debe("estado sin número: el de la rama", c == 200 and (r.get("pr") or {}).get("numero") == 190 and llamadas()[-1].startswith("pr view --json"))
for malo in ("191", 0, -1, True, 1.5):
    debe("número inválido %r → 400" % (malo,), pr.estado(W, malo) == (400, {"clave": "pr_error"}))
c, r = pr.integrar(W, 191)
l = llamadas()
debe("integra otro PR de la lista", c == 200 and any(x.startswith("pr view 191 ") for x in l) and "pr merge 191 --merge" in l)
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
c, r = panel.api_pr({"agente": "mi-app", "op": "lista"}, "es")
debe("op lista", c == 200 and [p["numero"] for p in r.get("prs", [])][:1] == [191])
c, r = panel.api_pr({"agente": "mi-app", "op": "estado", "numero": 195}, "es")
debe("op estado con número", c == 200 and r["pr"]["numero"] == 195)
c, r = panel.api_pr({"agente": "mi-app", "op": "estado", "numero": "x"}, "es")
debe("número inválido → 400 traducido", c == 400 and r.get("mensaje") == panel.CAT["es"]["pr_error"])
CLAVES = ("pr_abiertos", "pr_propio", "pr_atencion", "pr_sin_abiertos")
for i in panel.IDIOMAS:
    debe("claves en " + i, all(panel.CAT[i].get(k) for k in CLAVES) and "{n}" in panel.CAT[i].get("pr_abiertos", ""))
debe("#pr-lista en la pestaña", 'id="pr-lista"' in panel.pagina("es"))
js = panel.JS.replace(" ", "")
debe("js pide op:'lista'", "op:'lista'" in js)
debe("js crea .pr-item y manda el número elegido", "pr-item" in js and "op:'estado',numero:" in js)
sys.exit(1 if f else 0)
PY

echo "3. Manuales"
for m in manual.es manual; do
  if grep -q 'pr_abiertos\|PR abiertos\|open PRs' "$AQUI/docs/$m.md"; then
    echo "  ok   $m explica la lista de PR abiertos"
  else
    echo "  FAIL $m explica la lista de PR abiertos"; fallos=$((fallos + 1))
  fi
done

if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "$fallos bloque(s) fallaron."; exit 1; fi
