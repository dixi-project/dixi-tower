#!/usr/bin/env bash
# Copia la app ligera en <raíz>/usr con la estructura de un sistema Linux.
# La usan build-deb.sh (raíz del paquete) y build-appimage.sh (AppDir).
#
#   apps/linux/copiar-archivos.sh <raíz> [ruta-de-python]
set -euo pipefail
APP="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RAIZ_REPO="$(cd "$APP/../.." && pwd)"
DEST="${1:?falta la carpeta de destino}"
PYTHON="${2:-/usr/bin/python3}"
COMPARTIDO="$DEST/usr/share/dixi-tower-app"

install -d "$DEST/usr/bin" "$COMPARTIDO/locales" "$DEST/usr/share/applications" \
  "$DEST/usr/share/icons/hicolor/scalable/apps"
install -m 0644 "$APP/dixi_tower_app.py" "$COMPARTIDO/dixi_tower_app.py"
install -m 0644 "$APP/locales/es.json" "$APP/locales/en.json" "$COMPARTIDO/locales/"
install -m 0644 "$APP/dixi-tower.desktop" "$DEST/usr/share/applications/dixi-tower.desktop"
install -m 0644 "$RAIZ_REPO/src/dixi_tower/static/favicon.svg" "$DEST/usr/share/icons/hicolor/scalable/apps/dixi-tower.svg"
# Python del sistema: es el que trae PyGObject (python3-gi).
printf '#!/bin/sh\nexec %s /usr/share/dixi-tower-app/dixi_tower_app.py "$@"\n' "$PYTHON" > "$DEST/usr/bin/dixi-tower-app"
chmod 0755 "$DEST/usr/bin/dixi-tower-app"
