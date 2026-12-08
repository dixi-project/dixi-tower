#!/usr/bin/env bash
# Construye la app de macOS para una release: firmada con Developer ID y notarizada si están los
# secretos; si no, con firma ad hoc y un aviso (la app funciona, pero macOS avisa al abrirla).
#
# Variables (los secretos llegan por env desde release.yml):
#   MACOS_CERTIFICADO_P12     certificado «Developer ID Application» exportado como .p12, en base64
#   MACOS_CERTIFICADO_CLAVE   contraseña del .p12
#   MACOS_IDENTIDAD           identidad de firma, p. ej. «Developer ID Application: Nombre (TEAMID)»
#   MACOS_NOTARIA_APPLE_ID    Apple ID con el que se notariza
#   MACOS_NOTARIA_CLAVE       contraseña de app de ese Apple ID (appleid.apple.com)
#   MACOS_NOTARIA_EQUIPO      Team ID de la cuenta de Apple Developer
#   DIXI_MACOS_SALIDA         carpeta del .dmg (por defecto <repo>/dist)
#   DIXI_BUILD_MACOS          orden que construye (por defecto apps/macos/build.sh; las pruebas la cambian)
#
#   .github/scripts/app-macos.sh
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONSTRUIR="${DIXI_BUILD_MACOS:-$REPO/apps/macos/build.sh}"
export DIXI_MACOS_SALIDA="${DIXI_MACOS_SALIDA:-$REPO/dist}"
TEMPORAL="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dixi-tower-firma.XXXXXX")"
LLAVERO=""

limpiar() {
  if [ -n "$LLAVERO" ]; then security delete-keychain "$LLAVERO" >/dev/null 2>&1 || true; fi
  rm -rf "$TEMPORAL"
}
trap limpiar EXIT

if [ -z "${MACOS_CERTIFICADO_P12:-}" ]; then
  echo "::warning::Sin el secreto MACOS_CERTIFICADO_P12: la app de macOS sale con firma ad hoc y sin notarizar; macOS avisará al abrirla (clic derecho › Abrir)."
  unset DIXI_MACOS_IDENTIDAD
  "$CONSTRUIR"
  exit 0
fi

[ -n "${MACOS_IDENTIDAD:-}" ] || { echo "::error::Falta el secreto MACOS_IDENTIDAD (p. ej. «Developer ID Application: Nombre (TEAMID)»)." >&2; exit 1; }

# Llavero temporal con el certificado; se borra al salir, también si algo falla.
LLAVERO="$TEMPORAL/firma.keychain-db"
clave_llavero="$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')"
printf '%s' "$MACOS_CERTIFICADO_P12" | base64 --decode > "$TEMPORAL/certificado.p12"
security create-keychain -p "$clave_llavero" "$LLAVERO"
security set-keychain-settings -lut 21600 "$LLAVERO"
security unlock-keychain -p "$clave_llavero" "$LLAVERO"
security import "$TEMPORAL/certificado.p12" -k "$LLAVERO" -P "${MACOS_CERTIFICADO_CLAVE:-}" -T /usr/bin/codesign >/dev/null
rm -f "$TEMPORAL/certificado.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$clave_llavero" "$LLAVERO" >/dev/null
anteriores=()
while IFS= read -r l; do
  l="$(printf '%s' "$l" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')"
  [ -n "$l" ] && anteriores+=("$l")
done < <(security list-keychains -d user)
security list-keychains -d user -s "$LLAVERO" ${anteriores[@]+"${anteriores[@]}"}

DIXI_MACOS_IDENTIDAD="$MACOS_IDENTIDAD" "$CONSTRUIR"

DMG="$(ls "$DIXI_MACOS_SALIDA"/DixiTower-*.dmg 2>/dev/null | head -1)"
[ -n "$DMG" ] || { echo "::error::No encontré el .dmg en $DIXI_MACOS_SALIDA." >&2; exit 1; }

if [ -z "${MACOS_NOTARIA_APPLE_ID:-}" ] || [ -z "${MACOS_NOTARIA_CLAVE:-}" ] || [ -z "${MACOS_NOTARIA_EQUIPO:-}" ]; then
  echo "::warning::La app de macOS está firmada pero sin notarizar: faltan MACOS_NOTARIA_APPLE_ID, MACOS_NOTARIA_CLAVE o MACOS_NOTARIA_EQUIPO. macOS avisará al abrirla."
  exit 0
fi

echo "Notarizando $(basename "$DMG") (puede tardar unos minutos)…"
xcrun notarytool submit "$DMG" --apple-id "$MACOS_NOTARIA_APPLE_ID" --password "$MACOS_NOTARIA_CLAVE" \
  --team-id "$MACOS_NOTARIA_EQUIPO" --wait --output-format json > "$TEMPORAL/notaria.json"
leer() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$TEMPORAL/notaria.json" "$1"; }
estado="$(leer status)"
envio="$(leer id)"
echo "Notarización $envio: $estado"
if [ "$estado" != Accepted ]; then
  echo "::error::Apple no aceptó la notarización ($estado). Registro:" >&2
  xcrun notarytool log "$envio" --apple-id "$MACOS_NOTARIA_APPLE_ID" --password "$MACOS_NOTARIA_CLAVE" \
    --team-id "$MACOS_NOTARIA_EQUIPO" >&2 || true
  exit 1
fi
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
echo "App de macOS firmada, notarizada y con el ticket grapado: $DMG"
