#!/usr/bin/env bash
# Publicación al integrar: si un PR integrado en main cambia la versión, la CI crea la etiqueta
# v<versión> y publica; la aprobación del entorno «pypi» sigue siendo de la persona.
#
# Contrato que fijan estas pruebas:
#   .github/scripts/version-a-publicar.sh   lee __version__ de src/dixi_tower/__init__.py y escribe
#             en $GITHUB_OUTPUT etiqueta=v<versión> y publicar=true|false:
#               - etiqueta empujada (GITHUB_REF_TYPE=tag): publicar=true si coincide con la versión;
#                 si no coincide, sale con error.
#               - push a main con la etiqueta ya existente: publicar=false, sin tocar nada.
#               - push a main sin la etiqueta: crea la etiqueta anotada en ese commit, la empuja a
#                 origin y publicar=true.
#   release.yml   se dispara con push a main y con etiquetas v*; permisos de escritura solo en los
#             trabajos que crean la etiqueta y la release de GitHub; construir depende de la
#             versión a publicar y solo corre con publicar=true, sobre la etiqueta; PyPI conserva
#             el entorno «pypi» (aprobación); al final crea la release de GitHub con notas.
#
#   tests/release-automatica.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUION="$AQUI/.github/scripts/version-a-publicar.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-release.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fallos=0
debe() { if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }

echo "1. Versión a publicar"
export GIT_AUTHOR_NAME=prueba GIT_AUTHOR_EMAIL=prueba@example.com GIT_COMMITTER_NAME=prueba GIT_COMMITTER_EMAIL=prueba@example.com
git init -q --bare "$T/origen.git"
git init -q -b main "$T/repo" && cd "$T/repo" || exit 1
mkdir -p src/dixi_tower && printf '__version__ = "1.2.3"\n' > src/dixi_tower/__init__.py
git add . && git commit -q -m inicial && git remote add origin "$T/origen.git" && git push -q origin main
correr() { : > "$T/salida"; GITHUB_OUTPUT="$T/salida" GITHUB_REF_TYPE="$1" GITHUB_REF_NAME="$2" bash "$GUION" >"$T/log" 2>&1; }
valor() { sed -n "s/^$1=//p" "$T/salida" | tail -1; }

[ -f "$GUION" ]; debe "existe .github/scripts/version-a-publicar.sh" $?
correr branch main; r=$?
[ $r = 0 ] && [ "$(valor etiqueta)" = v1.2.3 ] && [ "$(valor publicar)" = true ]; debe "main sin etiqueta: etiqueta=v1.2.3 y publicar=true" $?
git ls-remote --tags origin | grep -q "refs/tags/v1.2.3$"; debe "crea la etiqueta y la empuja a origin" $?
[ "$(git cat-file -t v1.2.3 2>/dev/null)" = tag ]; debe "la etiqueta es anotada" $?
[ "$(git rev-list -n1 v1.2.3 2>/dev/null)" = "$(git rev-parse HEAD)" ]; debe "apunta al commit integrado" $?
correr branch main; r=$?
[ $r = 0 ] && [ "$(valor publicar)" = false ]; debe "main con la etiqueta ya creada: publicar=false" $?
antes="$(git ls-remote origin 'refs/tags/v1.2.3^{}' | cut -f1)"
printf 'x\n' > otro && git add otro && git commit -q -m "sin cambio de versión" && git push -q origin main
correr branch main; r=$?
[ $r = 0 ] && [ "$(valor publicar)" = false ] && [ -n "$antes" ] && [ "$(git ls-remote origin 'refs/tags/v1.2.3^{}' | cut -f1)" = "$antes" ]; debe "un commit sin cambio de versión no publica ni mueve la etiqueta" $?
printf '__version__ = "1.2.4"\n' > src/dixi_tower/__init__.py && git commit -qam "versión 1.2.4" && git push -q origin main
correr branch main; r=$?
[ $r = 0 ] && [ "$(valor etiqueta)" = v1.2.4 ] && [ "$(valor publicar)" = true ] && git ls-remote --tags origin | grep -q "refs/tags/v1.2.4$"; debe "versión nueva integrada: crea v1.2.4 y publica" $?
correr tag v1.2.4; r=$?
[ $r = 0 ] && [ "$(valor publicar)" = true ] && [ "$(valor etiqueta)" = v1.2.4 ]; debe "etiqueta empujada a mano que coincide: publicar=true" $?
correr tag v9.9.9; r=$?
[ $r != 0 ]; debe "etiqueta empujada que no coincide con la versión: error" $?
cd "$AQUI" || exit 1

echo "2. release.yml"
if ! python3 -c "import yaml" 2>/dev/null; then
  echo "  (omitido: falta PyYAML; en ubuntu-latest viene instalado)"
else
python3 - "$AQUI/.github/workflows/release.yml" <<'PY' || fallos=$((fallos + 1))
import sys, yaml
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
w = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
on = w.get(True) or w.get("on") or {}
push = on.get("push") or {}
debe("se dispara con push a main y con etiquetas v*", "main" in (push.get("branches") or []) and "v*" in (push.get("tags") or []))
debe("permisos globales solo de lectura", (w.get("permissions") or {}).get("contents") == "read")
jobs = w["jobs"]
ver = [k for k, j in jobs.items() if any("version-a-publicar.sh" in str(s.get("run", "")) for s in j.get("steps", []))]
debe("un trabajo corre version-a-publicar.sh", len(ver) == 1)
if ver:
    v = jobs[ver[0]]
    debe("ese trabajo puede escribir (crear la etiqueta)", (v.get("permissions") or {}).get("contents") == "write")
    debe("y expone etiqueta y publicar", {"etiqueta", "publicar"} <= set(v.get("outputs") or {}))
    c = jobs.get("construir", {})
    needs = c.get("needs") if isinstance(c.get("needs"), list) else [c.get("needs")]
    debe("construir depende de la versión y solo corre con publicar=true",
         ver[0] in needs and "publicar" in str(c.get("if", "")) and "true" in str(c.get("if", "")))
    co = [s for s in c.get("steps", []) if str(s.get("uses", "")).startswith("actions/checkout")]
    debe("construir trabaja sobre la etiqueta", bool(co) and "etiqueta" in str((co[0].get("with") or {}).get("ref", "")))
    otros = [k for k, j in jobs.items() if k != ver[0] and (j.get("permissions") or {}).get("contents") == "write"]
    gh = [k for k in otros if any("gh release create" in str(s.get("run", "")) for s in jobs[k].get("steps", []))]
    debe("solo la release de GitHub escribe además", len(otros) == 1 and gh == otros)
    if gh:
        g = jobs[gh[0]]
        n = g.get("needs") if isinstance(g.get("needs"), list) else [g.get("needs")]
        debe("la release de GitHub va después de PyPI, con notas", "pypi" in n and "--generate-notes" in str(g))
p = jobs.get("pypi", {})
debe("PyPI conserva el entorno «pypi» (aprobación)", (p.get("environment") or {}).get("name") == "pypi")
sys.exit(1 if f else 0)
PY
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
