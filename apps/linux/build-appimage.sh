#!/usr/bin/env bash
# Prepara dist/DixiTower.AppDir y, si hay appimagetool, dist/DixiTower-<versión>-<arq>.AppImage.
#
# AppImage «ligera»: no embebe Python, GTK ni WebKitGTK; usa los del sistema
# (python3-gi, gir1.2-gtk-3.0, gir1.2-webkit2-4.1), como el .deb.
#
# appimagetool: ruta en APPIMAGETOOL o en el PATH. Con APPIMAGETOOL=no, o si no está,
# deja solo el AppDir y lo dice (la CI lo descargará en el PR de publicación).
#
#   apps/linux/build-appimage.sh       (salida en dist/; DIST=/otra/carpeta para cambiarla)
set -euo pipefail
APP="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RAIZ_REPO="$(cd "$APP/../.." && pwd)"
DIST="${DIST:-$RAIZ_REPO/dist}"
VERSION="$(sed -n 's/^__version__ *= *"\(.*\)".*/\1/p' "$RAIZ_REPO/src/dixi_tower/__init__.py")"
[ -n "$VERSION" ] || { echo "build-appimage: no encontré __version__ en src/dixi_tower/__init__.py" >&2; exit 1; }

APPDIR="$DIST/DixiTower.AppDir"
rm -rf "$APPDIR"
mkdir -p "$DIST"
"$APP/copiar-archivos.sh" "$APPDIR" python3
cp "$APP/dixi-tower.desktop" "$APPDIR/dixi-tower.desktop"
cp "$RAIZ_REPO/src/dixi_tower/static/favicon.svg" "$APPDIR/dixi-tower.svg"
ln -sf dixi-tower.svg "$APPDIR/.DirIcon"
cat > "$APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
# Python del sistema (trae PyGObject); si no está en /usr/bin, el del PATH.
AQUI="$(dirname "$(readlink -f "$0")")"
PY=/usr/bin/python3
[ -x "$PY" ] || PY=python3
exec "$PY" "$AQUI/usr/share/dixi-tower-app/dixi_tower_app.py" "$@"
APPRUN
chmod 0755 "$APPDIR/AppRun"
echo "build-appimage: AppDir en $APPDIR"

HERRAMIENTA="${APPIMAGETOOL:-}"
if [ "$HERRAMIENTA" = no ]; then
  echo "build-appimage: APPIMAGETOOL=no: no uso appimagetool ni genero el .AppImage (solo el AppDir)"
  exit 0
fi
[ -n "$HERRAMIENTA" ] || HERRAMIENTA="$(command -v appimagetool || true)"
if [ -z "$HERRAMIENTA" ] || [ ! -x "$HERRAMIENTA" ]; then
  echo "build-appimage: no encontré appimagetool (APPIMAGETOOL o PATH); queda solo el AppDir"
  exit 0
fi
ARQ="${ARCH:-$(uname -m)}"
SALIDA="$DIST/DixiTower-${VERSION}-${ARQ}.AppImage"
ARCH="$ARQ" "$HERRAMIENTA" --no-appstream "$APPDIR" "$SALIDA"
echo "build-appimage: $SALIDA"
