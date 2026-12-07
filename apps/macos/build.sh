#!/usr/bin/env bash
# Construye la app de escritorio de macOS: dist/Dixi Tower.app y dist/DixiTower-<versión>.dmg.
#
# Variables (todas opcionales):
#   DIXI_MACOS_ARCHS      arquitecturas, por defecto «arm64 x86_64» (app universal)
#   DIXI_MACOS_SALIDA     carpeta de salida, por defecto <repo>/dist
#   DIXI_MACOS_BUILD      carpeta de compilación, por defecto <repo>/build/macos
#   DIXI_MACOS_IDENTIDAD  identidad de firma (Developer ID Application: …); sin ella, firma ad hoc
#
#   apps/macos/build.sh
set -euo pipefail
[ "$(uname -s)" = Darwin ] || { echo "build.sh: solo en macOS" >&2; exit 1; }

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$APP_DIR/../.." && pwd)"
VERSION="$(sed -n 's/^__version__ = "\(.*\)"/\1/p' "$REPO/src/dixi_tower/__init__.py")"
[ -n "$VERSION" ] || { echo "build.sh: no encuentro __version__" >&2; exit 1; }
ARCHS="${DIXI_MACOS_ARCHS:-arm64 x86_64}"
SALIDA="${DIXI_MACOS_SALIDA:-$REPO/dist}"
BUILD="${DIXI_MACOS_BUILD:-$REPO/build/macos}"
APP="$SALIDA/Dixi Tower.app"
DMG="$SALIDA/DixiTower-$VERSION.dmg"

echo "Dixi Tower $VERSION para macOS ($ARCHS)"
banderas=()
for a in $ARCHS; do banderas+=(--arch "$a"); done
swift build -c release --package-path "$APP_DIR" --scratch-path "$BUILD/swift" --product DixiTower "${banderas[@]}"
binario="$(swift build -c release --package-path "$APP_DIR" --scratch-path "$BUILD/swift" --product DixiTower "${banderas[@]}" --show-bin-path)/DixiTower"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/locales" "$SALIDA"
cp "$binario" "$APP/Contents/MacOS/DixiTower"
sed "s/@VERSION@/$VERSION/g" "$APP_DIR/Info.plist" > "$APP/Contents/Info.plist"
cp "$APP_DIR"/Resources/locales/*.json "$APP/Contents/Resources/locales/"
# Carpetas .lproj: macOS solo traduce sus menús propios si la app declara esos idiomas
mkdir -p "$APP/Contents/Resources/es.lproj" "$APP/Contents/Resources/en.lproj"

rm -rf "$BUILD/AppIcon.iconset"
swift "$APP_DIR/scripts/icono.swift" "$REPO/src/dixi_tower/static/favicon.svg" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

if [ -n "${DIXI_MACOS_IDENTIDAD:-}" ]; then
  codesign --force --timestamp --options runtime --sign "$DIXI_MACOS_IDENTIDAD" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

rm -f "$DMG"
etapa="$BUILD/dmg"
rm -rf "$etapa" && mkdir -p "$etapa"
cp -R "$APP" "$etapa/"
ln -s /Applications "$etapa/Applications"
hdiutil create -quiet -volname "Dixi Tower" -srcfolder "$etapa" -fs HFS+ -format UDZO "$DMG"
if [ -n "${DIXI_MACOS_IDENTIDAD:-}" ]; then
  codesign --force --timestamp --sign "$DIXI_MACOS_IDENTIDAD" "$DMG"
fi
echo "Listo: $APP"
echo "Listo: $DMG"
