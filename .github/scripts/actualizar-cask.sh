#!/usr/bin/env bash
# Pone en la cask de Homebrew la versión publicada y el sha256 de su .dmg.
#
#   .github/scripts/actualizar-cask.sh <versión> <archivo .dmg> [cask]   (cask: Casks/dixi-tower.rb)
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1:-}"
DMG="${2:-}"
CASK="${3:-$REPO/Casks/dixi-tower.rb}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo "actualizar-cask: versión no válida: «$VERSION»" >&2; exit 2; }
[ -f "$DMG" ] || { echo "actualizar-cask: no existe el .dmg «$DMG»" >&2; exit 2; }
[ -f "$CASK" ] || { echo "actualizar-cask: no existe la cask «$CASK»" >&2; exit 2; }
SHA="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$DMG")"
python3 - "$CASK" "$VERSION" "$SHA" <<'PY'
import re, sys
ruta, version, sha = sys.argv[1:]
texto = open(ruta, encoding="utf-8").read()
texto, nv = re.subn(r'^  version "[^"]*"$', f'  version "{version}"', texto, count=1, flags=re.M)
texto, ns = re.subn(r'^  sha256 "[^"]*"$', f'  sha256 "{sha}"', texto, count=1, flags=re.M)
if nv != 1 or ns != 1:
    sys.exit("actualizar-cask: no encontré las líneas version y sha256 de la cask")
open(ruta, "w", encoding="utf-8").write(texto)
PY
echo "Cask: versión $VERSION, sha256 $SHA"
