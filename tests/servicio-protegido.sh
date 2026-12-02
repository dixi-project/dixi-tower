#!/usr/bin/env bash
# tests/servicio.sh solo corre donde no puede romper nada.
#
# Contrato que fijan estas pruebas:
#   tests/servicio.sh instala el servicio de verdad, usa la sesión tmux `dixi-tower` y al salir
#   hace `tmux kill-server`. En el equipo de alguien que usa Dixi Tower eso apagaría sus agentes
#   y reemplazaría su servicio. Por eso sale con código 2 sin tocar nada:
#     - sin CI=true ni DIXI_TOWER_PROBAR_SERVICIO=1 (ya era así);
#     - fuera de Linux, aunque tenga la variable (la prueba es de systemd);
#     - si ya hay un servicio instalado (~/.config/systemd/user/dixi-tower.service);
#     - si ya hay una sesión tmux `dixi-tower` (agentes de alguien).
#
# Seguro de correr en cualquier equipo: el dixi-tower que ve servicio.sh es uno falso que solo
# anota que lo llamaron, con HOME y servidor tmux propios.
#
#   tests/servicio-protegido.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-servicio-protegido.XXXXXX")"
TM_DIR="$(mktemp -d /tmp/dtp.XXXXXX)"; export TMUX_TMPDIR="$TM_DIR"; unset TMUX TMUX_PANE
limpiar() { tmux kill-server 2>/dev/null; rm -rf "$T" "$TM_DIR"; }
trap limpiar EXIT
fallos=0
ok()   { echo "  ok   $1"; }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }

mkdir -p "$T/home" "$T/bin"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/llamadas"\nexit 1\n' "$T" > "$T/bin/dixi-tower-falso"
chmod +x "$T/bin/dixi-tower-falso"
SO="$(uname -s)"

# corre <descripción> <mensaje esperado> [VAR=valor…]: servicio.sh debe salir con 2, decir por
# qué y no llamar a dixi-tower.
corre() {
  local desc="$1" espera="$2" salida codigo; shift 2
  rm -f "$T/llamadas"
  salida="$(env -u CI -u DIXI_TOWER_PROBAR_SERVICIO HOME="$T/home" DIXI_TOWER_BIN="$T/bin/dixi-tower-falso" \
    "$@" "$AQUI/tests/servicio.sh" 2>&1)"; codigo=$?
  if [ "$codigo" = 2 ] && [ ! -e "$T/llamadas" ] && grep -qi -- "$espera" <<<"$salida"; then ok "$desc"
  else mal "$desc"; printf '%s\n' "código $codigo; llamadas: $(cat "$T/llamadas" 2>/dev/null)" "$salida" | tail -n 5 | sed 's/^/         | /'; fi
}

echo "tests/servicio.sh se niega a correr donde haría daño"
corre "sin CI ni DIXI_TOWER_PROBAR_SERVICIO" "CI=true"
if [ "$SO" != Linux ]; then
  corre "fuera de Linux, aunque tenga DIXI_TOWER_PROBAR_SERVICIO=1" "Linux" DIXI_TOWER_PROBAR_SERVICIO=1
else
  mkdir -p "$T/home/.config/systemd/user"; : > "$T/home/.config/systemd/user/dixi-tower.service"
  corre "con un servicio ya instalado" "dixi-tower.service" CI=true
  rm -f "$T/home/.config/systemd/user/dixi-tower.service"
  tmux new-session -d -s dixi-tower 'sleep 300'
  corre "con una sesión tmux dixi-tower abierta" "dixi-tower" CI=true
  if tmux has-session -t '=dixi-tower' 2>/dev/null; then ok "la sesión dixi-tower sigue viva"
  else mal "la sesión dixi-tower sigue viva"; fi
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
