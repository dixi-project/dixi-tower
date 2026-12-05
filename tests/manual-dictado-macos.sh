#!/usr/bin/env bash
# Manual: en macOS, el reconocimiento en el equipo de Chrome necesita el dictado del sistema
# con el idioma del panel. Sin él, Chrome oye la voz pero no transcribe nada (visto en
# Chrome 158 con macOS: sin paquetes de voz en el perfil y transcripción en cuanto se activó).
#
# Contrato que fijan estas pruebas:
#   - docs/manual.es.md nombra «Ajustes del Sistema › Teclado › Dictado» y docs/manual.md
#     «System Settings › Keyboard › Dictation», junto a la explicación de la escucha colgada
#   - ambos dicen cómo comprobarlo (dictar en otra app, p. ej. Notas / Notes)
#
#   tests/manual-dictado-macos.sh
set -uo pipefail
cd "$(dirname "$0")/.."
f=0
debe() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; f=$((f+1)); fi; }
parrafo() { awk '/15 (segundos|seconds)/{en=1} en{print} en&&/^$/{exit}' "$1"; awk '/15 (segundos|seconds)/{en=1;next} en&&/^$/{c++} en&&c==1{print} c==2{exit}' "$1"; }
es="$(parrafo docs/manual.es.md)"; en="$(parrafo docs/manual.md)"
debe "el manual en español nombra Ajustes del Sistema › Teclado › Dictado" '[[ "$es" == *"Ajustes del Sistema › Teclado › Dictado"* ]]'
debe "el manual en inglés nombra System Settings › Keyboard › Dictation" '[[ "$en" == *"System Settings › Keyboard › Dictation"* ]]'
debe "el manual en español dice cómo comprobarlo en Notas" '[[ "$es" == *"Notas"* ]]'
debe "el manual en inglés dice cómo comprobarlo en Notes" '[[ "$en" == *"Notes"* ]]'
[ "$f" = 0 ] && { echo; echo "Todo pasó."; } || { echo; echo "Hubo fallos."; exit 1; }
