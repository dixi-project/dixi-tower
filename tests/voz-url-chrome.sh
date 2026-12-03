#!/usr/bin/env bash
# El aviso de que Chrome no transcribe debe llevar a una página que exista:
#   la configuración de accesibilidad (Subtítulos automáticos), donde Chrome
#   gestiona los paquetes de voz en el equipo. chrome://on-device-speech-recognition
#   no existe (ERR_INVALID_URL) y no debe aparecer en catálogos ni manuales.
set -euo pipefail
cd "$(dirname "$0")/.."
fallos=0
if grep -rn 'chrome://on-device-speech-recognition' src docs README*.md CHANGELOG.md >/dev/null; then
  echo "  FALLA  queda la dirección inexistente chrome://on-device-speech-recognition"; fallos=1
else echo "  ok   no queda la dirección inexistente"; fi
for i in es en pt fr de; do
  if python3 -c "import json,sys;sys.exit(0 if 'chrome://settings/accessibility' in json.load(open('src/dixi_tower/locales/$i.json'))['voz_sin_texto'] else 1)"; then
    echo "  ok   voz_sin_texto ($i) apunta a chrome://settings/accessibility"
  else echo "  FALLA  voz_sin_texto ($i) no apunta a chrome://settings/accessibility"; fallos=1; fi
done
for m in docs/manual.es.md docs/manual.md; do
  if grep -q 'chrome://settings/accessibility' "$m"; then echo "  ok   $m explica dónde reinstalar el idioma"
  else echo "  FALLA  $m no explica dónde reinstalar el idioma"; fallos=1; fi
done
[ "$fallos" = 0 ] && echo && echo "Todo pasó." || exit 1
