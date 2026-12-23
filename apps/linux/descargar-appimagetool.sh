#!/usr/bin/env bash
# Descarga appimagetool (x86_64) en <carpeta> e imprime su ruta en la última línea.
# La usan la Release (trabajo app-linux) y la CI de cada PR (tests/linux-paquetes.sh).
#
#   apps/linux/descargar-appimagetool.sh <carpeta>
set -euo pipefail
DEST="${1:?falta la carpeta de destino}"
URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
mkdir -p "$DEST"
curl -fsSL --retry 3 -o "$DEST/appimagetool" "$URL"
chmod +x "$DEST/appimagetool"
echo "$DEST/appimagetool"
