#!/usr/bin/env bash
# Construye dist/dixi-tower-app_<versión>_all.deb con dpkg-deb.
#
# Paquete «ligero»: solo la ventana GTK. Usa Python 3, PyGObject, WebKitGTK, tmux y git
# del sistema (Depends) y el comando dixi-tower instalado aparte con uv o pipx: el
# asistente de primer uso lo ofrece si falta.
#
#   apps/linux/build-deb.sh            (salida en dist/; DIST=/otra/carpeta para cambiarla)
set -euo pipefail
APP="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RAIZ_REPO="$(cd "$APP/../.." && pwd)"
DIST="${DIST:-$RAIZ_REPO/dist}"
MAINTAINER="${MAINTAINER:-Dixi Project <noreply@dixi-project.com>}"
VERSION="$(sed -n 's/^__version__ *= *"\(.*\)".*/\1/p' "$RAIZ_REPO/src/dixi_tower/__init__.py")"
[ -n "$VERSION" ] || { echo "build-deb: no encontré __version__ en src/dixi_tower/__init__.py" >&2; exit 1; }
command -v dpkg-deb >/dev/null 2>&1 || { echo "build-deb: falta dpkg-deb (paquete dpkg-dev en Debian/Ubuntu)" >&2; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-deb.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
PAQ="$TMP/dixi-tower-app"
"$APP/copiar-archivos.sh" "$PAQ" /usr/bin/python3
install -d "$PAQ/DEBIAN"
TAM="$(du -sk "$PAQ/usr" | cut -f1)"
cat > "$PAQ/DEBIAN/control" <<CONTROL
Package: dixi-tower-app
Version: $VERSION
Section: devel
Priority: optional
Architecture: all
Maintainer: $MAINTAINER
Installed-Size: $TAM
Depends: python3, python3-gi, gir1.2-gtk-3.0, gir1.2-webkit2-4.1 | gir1.2-webkit2-4.0, tmux, git
Recommends: pipx
Homepage: https://dixi-tower.dixi-project.com/
Description: Desktop app for Dixi Tower, the local control tower for coding agents
 Opens the Dixi Tower panel (http://localhost:4310/) in a GTK window.
 If the dixi-tower command is missing, a first-run assistant offers to
 install it with uv or pipx and starts the panel as a systemd user service.
CONTROL
mkdir -p "$DIST"
SALIDA="$DIST/dixi-tower-app_${VERSION}_all.deb"
dpkg-deb --root-owner-group --build "$PAQ" "$SALIDA" >/dev/null
echo "build-deb: $SALIDA"
