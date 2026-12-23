#!/usr/bin/env bash
# Paquetes de Linux de verdad: construye el .deb y la AppImage como la Release, instala el .deb
# con apt (con sus dependencias GTK y WebKitGTK), lo arranca en modo --paso, lo desinstala y
# arranca la AppImage. Corre en la CI de cada PR (trabajo app-linux, Ubuntu) para no descubrir
# fallos de Linux solo al publicar.
#
# Requisitos: Linux con apt, sudo sin contraseña y APPIMAGETOOL apuntando a appimagetool
# (apps/linux/descargar-appimagetool.sh lo descarga). Fuera de Linux se salta.
#
# Contrato:
#   apps/linux/descargar-appimagetool.sh <carpeta>  descarga appimagetool en <carpeta> e imprime su ruta
#   dist/dixi-tower-app_<versión>_all.deb           Package dixi-tower-app, la versión de __init__.py
#   dist/DixiTower-<versión>-x86_64.AppImage        ejecutable
#   dixi-tower-app --paso                           «asistente» sin dixi-tower; «arrancar» con
#                                                   dixi-tower y sin panel; «ventana» si el panel responde
#
#   tests/linux-paquetes.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ "$(uname -s)" != Linux ] || ! command -v apt-get >/dev/null 2>&1; then
  echo "linux-paquetes: se salta (necesita Linux con apt)"
  exit 0
fi
FALLOS=0
ok()   { echo "  ok    $1"; }
mal()  { echo "  FAIL  $1"; FALLOS=$((FALLOS + 1)); }
debe() { if eval "$2"; then ok "$1"; else mal "$1"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-linux-paquetes.XXXXXX")"
DIST="$T/dist"
PIDS=()
limpiar() { for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null; done; rm -rf "$T"; }
trap limpiar EXIT

VERSION="$(sed -n 's/^__version__ *= *"\(.*\)".*/\1/p' "$AQUI/src/dixi_tower/__init__.py")"
echo "== Versión $VERSION"

echo "== appimagetool"
debe "existe apps/linux/descargar-appimagetool.sh" '[ -x "$AQUI/apps/linux/descargar-appimagetool.sh" ]'
if [ -z "${APPIMAGETOOL:-}" ] && [ -x "$AQUI/apps/linux/descargar-appimagetool.sh" ]; then
  APPIMAGETOOL="$("$AQUI/apps/linux/descargar-appimagetool.sh" "$T/herramientas" | tail -1)"
fi
export APPIMAGETOOL="${APPIMAGETOOL:-}" APPIMAGE_EXTRACT_AND_RUN=1
debe "appimagetool es ejecutable" '[ -n "$APPIMAGETOOL" ] && [ -x "$APPIMAGETOOL" ]'

echo "== Construir"
debe "build-deb.sh termina bien" 'DIST="$DIST" "$AQUI/apps/linux/build-deb.sh" >"$T/deb.log" 2>&1'
debe "build-appimage.sh termina bien" 'DIST="$DIST" "$AQUI/apps/linux/build-appimage.sh" >"$T/appimage.log" 2>&1'
DEB="$DIST/dixi-tower-app_${VERSION}_all.deb"
APPIMAGE="$DIST/DixiTower-${VERSION}-x86_64.AppImage"
debe "existe el .deb con la versión" '[ -s "$DEB" ]'
debe "existe la AppImage con la versión y es ejecutable" '[ -x "$APPIMAGE" ]'

echo "== Contenido del .deb"
debe "Package es dixi-tower-app" '[ "$(dpkg-deb -f "$DEB" Package 2>/dev/null)" = dixi-tower-app ]'
debe "Version es la de __init__.py" '[ "$(dpkg-deb -f "$DEB" Version 2>/dev/null)" = "$VERSION" ]'
debe "Depends pide WebKitGTK" 'dpkg-deb -f "$DEB" Depends 2>/dev/null | grep -q gir1.2-webkit2'
CONT="$(dpkg-deb -c "$DEB" 2>/dev/null)"
for f in usr/bin/dixi-tower-app usr/share/dixi-tower-app/dixi_tower_app.py usr/share/applications/dixi-tower.desktop usr/share/icons/hicolor/scalable/apps/dixi-tower.svg; do
  debe "el .deb trae /$f" 'grep -q "\./$f\$" <<<"$CONT"'
done

echo "== Instalar el .deb con apt"
sudo apt-get update -qq >/dev/null 2>&1
debe "apt instala el .deb y sus dependencias" 'sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$DEB" >"$T/apt.log" 2>&1'
debe "dixi-tower-app queda en /usr/bin" '[ -x /usr/bin/dixi-tower-app ]'
cat > "$T/comprobar_gtk.py" <<'PY'
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk  # noqa: F401
for v in ("4.1", "4.0"):
    try:
        gi.require_version("WebKit2", v)
        break
    except ValueError:
        pass
else:
    raise SystemExit("no hay WebKit2")
from gi.repository import WebKit2  # noqa: F401
PY
debe "GTK 3 y WebKitGTK se importan con el Python del sistema" '/usr/bin/python3 "$T/comprobar_gtk.py" 2>"$T/gi.log"'
command -v desktop-file-validate >/dev/null 2>&1 && \
  debe "la entrada .desktop instalada es válida" 'desktop-file-validate /usr/share/applications/dixi-tower.desktop'

echo "== Arrancar en modo --paso"
VACIO="$T/vacio"; mkdir -p "$VACIO" "$T/home"
paso() { env -i HOME="$T/home" PATH="$1" DIXI_TOWER_APP_PANEL="${2:-http://127.0.0.1:9/}" /usr/bin/dixi-tower-app --paso 2>"$T/paso.log"; }
debe "sin dixi-tower: asistente" '[ "$(paso "$VACIO:/usr/bin:/bin")" = asistente ]'
FALSO="$T/falso"; mkdir -p "$FALSO"; printf '#!/bin/sh\nexit 0\n' > "$FALSO/dixi-tower"; chmod +x "$FALSO/dixi-tower"
debe "con dixi-tower y sin panel: arrancar" '[ "$(paso "$FALSO:/usr/bin:/bin")" = arrancar ]'
SALUD="$T/panel/api"; mkdir -p "$SALUD"; printf '{"ok": true}' > "$SALUD/salud"
(cd "$T/panel" && exec python3 -m http.server 4398 --bind 127.0.0.1 >/dev/null 2>&1) & PIDS+=($!)
for _ in $(seq 1 50); do curl -fs http://127.0.0.1:4398/api/salud >/dev/null 2>&1 && break; sleep 0.1; done
debe "con dixi-tower y el panel respondiendo: ventana" '[ "$(paso "$FALSO:/usr/bin:/bin" http://127.0.0.1:4398/)" = ventana ]'
debe "--help responde" 'env -i HOME="$T/home" PATH=/usr/bin:/bin /usr/bin/dixi-tower-app --help >/dev/null 2>&1'

echo "== AppImage"
debe "la AppImage arranca en modo --paso: asistente" \
  '[ "$(env -i HOME="$T/home" PATH="$VACIO:/usr/bin:/bin" APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGE" --paso 2>"$T/ai.log")" = asistente ]'

echo "== Desinstalar el .deb"
debe "apt quita el paquete" 'sudo DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq dixi-tower-app >/dev/null 2>&1'
debe "no queda /usr/bin/dixi-tower-app" '[ ! -e /usr/bin/dixi-tower-app ]'
debe "no queda la entrada .desktop" '[ ! -e /usr/share/applications/dixi-tower.desktop ]'

# Copia de los paquetes para el artefacto de la CI (versión del PR).
if [ -n "${SALIDA_PAQUETES:-}" ]; then
  mkdir -p "$SALIDA_PAQUETES" && cp "$DEB" "$APPIMAGE" "$SALIDA_PAQUETES/" 2>/dev/null
fi

if [ "$FALLOS" -gt 0 ]; then
  for f in deb appimage apt gi paso ai; do [ -s "$T/$f.log" ] && { echo "--- $f.log"; tail -20 "$T/$f.log"; }; done
  echo "$FALLOS fallaron."; exit 1
fi
echo "Todo pasó."
