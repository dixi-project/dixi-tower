#!/usr/bin/env bash
# App de macOS universal: build.sh, con sus arquitecturas por defecto, deja un ejecutable con
# arm64 y x86_64, sea cual sea la máquina que compila (la Release usa macos-15-intel).
#
# Solo corre en macOS con Swift; en otro sistema se omite.
#
#   tests/app-macos-universal.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ "$(uname)" != Darwin ] || ! command -v swift >/dev/null; then
  echo "  (omitido: hace falta macOS con Swift)"; exit 0
fi
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-univ.XXXXXX")"
trap 'rm -rf "$T"' EXIT
unset DIXI_MACOS_ARCHS
echo "Máquina: $(uname -m)"
if ! DIXI_MACOS_SALIDA="$T/dist" DIXI_MACOS_BUILD="$T/build" bash "$AQUI/apps/macos/build.sh" >"$T/build.log" 2>&1; then
  echo "  FAIL build.sh universal"; tail -n 25 "$T/build.log"; exit 1
fi
bin="$(find "$T/dist" -path '*Contents/MacOS/DixiTower' -type f | head -1)"
archs="$(lipo -archs "$bin" 2>/dev/null)"
echo "Arquitecturas: $archs"
fallos=0
for a in arm64 x86_64; do
  if [[ " $archs " == *" $a "* ]]; then echo "  ok   incluye $a"; else echo "  FAIL incluye $a"; fallos=$((fallos + 1)); fi
done
if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else exit 1; fi
