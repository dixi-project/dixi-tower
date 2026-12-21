#!/usr/bin/env bash
# Pestaña «PR y CI» con el worktree del agente en HEAD separado (sin rama).
#
# `gh pr view` sin número falla con «could not determine current branch … not on any branch».
# No es un error: esa posición no tiene PR. La pestaña debe tratarlo como «sin PR» y seguir
# mostrando la lista de PR abiertos, no «No se pudo leer el pull request».
#
# Contrato que fijan estas pruebas (con un `gh` falso):
#   pr.py  estado(raiz) con HEAD separado → (200, {"pr": None}).
#          estado(raiz, numero) y otros fallos de gh siguen dando 502 pr_error.
#
#   tests/pr-sin-rama.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-prs.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/repo"
cat >"$T/bin/gh" <<'GH'
#!/usr/bin/env bash
# gh falso: sin número → el mensaje real de gh con HEAD separado; con número 7 → fallo genérico.
if [ "$1 $2" = "pr view" ]; then
  if [ "${3:-}" = "7" ]; then echo "GraphQL: Could not resolve to a PullRequest" >&2; exit 1; fi
  echo "could not determine current branch: failed to run git: not on any branch" >&2; exit 1
fi
echo "[]"
GH
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH" SRC T

python3 -B - <<'PY'
import os, sys
sys.path.insert(0, os.path.dirname(os.environ["SRC"]))
from dixi_tower import pr
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
r = os.path.join(os.environ["T"], "repo")
debe("HEAD separado → sin PR, no error", pr.estado(r) == (200, {"pr": None}))
debe("número inexistente → sigue siendo error", pr.estado(r, 7) == (502, {"clave": "pr_error"}))
debe("la lista sigue respondiendo", pr.lista(r) == (200, {"prs": []}))
sys.exit(1 if f else 0)
PY
s=$?
[ $s -eq 0 ] && echo "Todo pasó." || echo "Fallaron pruebas."
exit $s
