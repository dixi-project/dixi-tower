#!/usr/bin/env bash
# Cask de Homebrew de la app de macOS, en un tap dentro de este mismo repositorio:
#   brew tap dixi-project/dixi-tower https://github.com/dixi-project/dixi-tower
#   brew install --cask dixi-tower
#
# Contrato que fijan estas pruebas:
#   Casks/dixi-tower.rb   cask «dixi-tower»: versión y sha256 del .dmg publicado, url de la release
#             (v#{version}/DixiTower-#{version}.dmg), app «Dixi Tower.app», macOS 13 o posterior,
#             tmux como dependencia, livecheck de GitHub, zap con los datos de la app (y nunca los de
#             dixi-tower: ~/.agentes). Su versión es una ya publicada: no más nueva que la de
#             src/dixi_tower/__init__.py (el PR de versión la deja atrás hasta que se publica).
#   .github/scripts/actualizar-cask.sh <versión> <.dmg> [cask]   reescribe versión y sha256;
#             rechaza versiones raras y archivos que no existen; no toca nada más.
#   release.yml   la release de GitHub, si la app de macOS salió bien, actualiza la cask con el .dmg
#             publicado y abre un PR desde una rama cask/v<versión>-<intento> (cierra los anteriores
#             de esa versión); sin permisos nuevos de escritura fuera de ese trabajo.
#   Con brew (macOS, CI o DIXI_PRUEBA_BREW=1): la cask pasa `brew audit` y `brew fetch` (url y sha256).
#
#   tests/cask.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CASK="$AQUI/Casks/dixi-tower.rb"
GUION="$AQUI/.github/scripts/actualizar-cask.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-cask.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fallos=0
debe() { if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }
tiene() { grep -Eq -- "$1" "$CASK"; }

echo "1. Casks/dixi-tower.rb"
[ -f "$CASK" ]; debe "existe Casks/dixi-tower.rb" $?
if command -v ruby >/dev/null 2>&1; then ruby -c "$CASK" >/dev/null 2>&1; debe "es Ruby válido" $?; fi
tiene '^cask "dixi-tower" do$'; debe "se llama dixi-tower" $?
VERSION="$(sed -n 's/^__version__ = "\(.*\)"/\1/p' "$AQUI/src/dixi_tower/__init__.py")"
VCASK="$(sed -n 's/^  version "\([0-9][0-9.]*\)"$/\1/p' "$CASK")"
python3 -c 'import sys; v=lambda s: tuple(map(int, s.split("."))); sys.exit(0 if sys.argv[1] and v(sys.argv[1]) <= v(sys.argv[2]) else 1)' "$VCASK" "$VERSION" 2>/dev/null
debe "su versión ($VCASK) es una publicada: no más nueva que el paquete ($VERSION)" $?
tiene '^  sha256 "[0-9a-f]{64}"$'; debe "lleva el sha256 del .dmg" $?
tiene 'url "https://github.com/dixi-project/dixi-tower/releases/download/v#\{version\}/DixiTower-#\{version\}.dmg"'; debe "descarga el .dmg de la release de su versión" $?
tiene '^  app "Dixi Tower.app"$'; debe "instala «Dixi Tower.app»" $?
tiene '^  depends_on macos: :ventura$'; debe "pide macOS 13 (Ventura) o posterior, como la app" $?
! tiene 'depends_on macos: "'; debe "sin el formato de texto (\">= :ventura\"), obsoleto desde Homebrew 5.1.11" $?
tiene 'depends_on formula: "tmux"'; debe "instala tmux, que necesita el panel" $?
tiene 'strategy :github_latest'; debe "livecheck sigue las releases de GitHub" $?
tiene 'com\.dixi-project\.dixi-tower\.app'; debe "zap borra los datos de la app" $?
! tiene '\.agentes'; debe "zap no toca ~/.agentes (agentes y configuración de dixi-tower)" $?

echo "2. Actualizar la cask"
[ -x "$GUION" ]; debe "existe .github/scripts/actualizar-cask.sh" $?
cp "$CASK" "$T/c.rb"
printf 'dmg de prueba' > "$T/x.dmg"
esperado="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$T/x.dmg")"
bash "$GUION" 9.8.7 "$T/x.dmg" "$T/c.rb" >/dev/null 2>&1; r=$?
[ $r = 0 ] && grep -q '^  version "9.8.7"$' "$T/c.rb" && grep -q "^  sha256 \"$esperado\"$" "$T/c.rb"; debe "cambia versión y sha256" $?
[ "$(diff "$CASK" "$T/c.rb" | grep -c '^>')" = 2 ]; debe "y no cambia ninguna otra línea" $?
cp "$T/c.rb" "$T/antes.rb"
bash "$GUION" '9.8.7"; system("x' "$T/x.dmg" "$T/c.rb" >/dev/null 2>&1; r=$?
[ $r != 0 ] && cmp -s "$T/c.rb" "$T/antes.rb"; debe "rechaza una versión rara sin tocar la cask" $?
bash "$GUION" 9.8.8 "$T/no-existe.dmg" "$T/c.rb" >/dev/null 2>&1; r=$?
[ $r != 0 ] && cmp -s "$T/c.rb" "$T/antes.rb"; debe "rechaza un .dmg que no existe" $?

echo "3. release.yml"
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
jobs = w["jobs"]
g = jobs.get("release-github", {})
pasos = g.get("steps", [])
texto = "\n".join(str(s.get("run", "")) for s in pasos)
debe("la release de GitHub actualiza la cask", "actualizar-cask.sh" in texto)
debe("solo si la app de macOS salió bien", any("actualizar-cask.sh" in str(s.get("run", "")) and "app-macos" in str(s.get("if", "")) and "success" in str(s.get("if", "")) for s in pasos))
debe("con el .dmg descargado de los artefactos", "apps-dist/" in texto)
debe("abre un PR desde una rama cask/v<versión>", "gh pr create" in texto and "cask/v" in texto)
debe("cierra los PR anteriores de la cask de esa versión", "gh pr close" in texto)
debe("sin empujes forzados", "--force" not in texto and " -f " not in texto)
debe("y puede abrir PR (pull-requests: write)", (g.get("permissions") or {}).get("pull-requests") == "write")
co = [s for s in pasos if str(s.get("uses", "")).startswith("actions/checkout")]
debe("parte de main", bool(co) and str((co[0].get("with") or {}).get("ref", "")) == "main")
sys.exit(1 if f else 0)
PY
fi

echo "4. Homebrew"
if command -v brew >/dev/null 2>&1 && { [ -n "${CI:-}" ] || [ -n "${DIXI_PRUEBA_BREW:-}" ]; }; then
  TAP="dixi-prueba/cask-$$"
  export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1
  brew tap-new --no-git "$TAP" >/dev/null 2>&1
  dir="$(brew --repository "$TAP")"
  mkdir -p "$dir/Casks" && cp "$CASK" "$dir/Casks/"
  brew trust --tap "$TAP" >/dev/null 2>&1 || true   # Homebrew 7 solo carga casks de taps de confianza
  brew audit --cask --strict "$TAP/dixi-tower" > "$T/audit" 2>&1; r=$?
  [ $r = 0 ]; debe "brew audit --strict sin errores" $?
  [ $r = 0 ] || sed 's/^/       /' "$T/audit" | tail -15
  brew info --cask "$TAP/dixi-tower" > "$T/info" 2>&1
  # Solo cuentan los avisos de este tap: con la app instalada, brew info también carga la del tap real.
  grep -i -A2 'deprecated' "$T/info" | grep -q "homebrew-${TAP#*/}/"; r=$?
  [ $r != 0 ]; debe "brew info carga la cask sin avisos de formato obsoleto" $?
  [ $r != 0 ] || grep -i -A2 'deprecated' "$T/info" | sed 's/^/       /' | head -6
  HOMEBREW_CACHE="$T/cache" brew fetch --cask "$TAP/dixi-tower" > "$T/fetch" 2>&1; r=$?
  [ $r = 0 ]; debe "brew fetch descarga el .dmg y su sha256 coincide" $?
  [ $r = 0 ] || sed 's/^/       /' "$T/fetch" | tail -10
  brew untrust --tap "$TAP" >/dev/null 2>&1 || true   # no dejar el tap temporal en ~/.homebrew/trust.json
  brew untap "$TAP" >/dev/null 2>&1
else
  echo "  (omitido: sin brew, o fuera de la CI sin DIXI_PRUEBA_BREW=1)"
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
