#!/usr/bin/env bash
# Pruebas del panel en 5 idiomas (es, en, pt, fr, de) y su selector compacto.
#
# Como tests/configuracion.sh: carpeta temporal, sesión tmux propia y panel propio en
# un puerto libre; no toca los datos ni los agentes de quien la ejecuta. Compatible con
# bash 3.2 (macOS) y Ubuntu.
#
#   tests/panel-idiomas.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-idiomas.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export T SRC AQUI HOME="$T/casa"
export DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_PROJECTS="$T/proyectos" DIXI_TOWER_SESSION="dixi-tower-idiomas-$$"
unset DIXI_AGENTES_HOME DIXI_PROYECTOS_DIR DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
export LANG=en_US.UTF-8
fallos=0 aciertos=0 PANEL_PID=""
ok()  { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal() { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 4 | cut -c1-220 | sed 's/^/         | /'; fi
  return 0
}
# Servidor tmux propio (TMUX_TMPDIR, en una ruta corta por el límite de sockets de macOS): las
# ventanas heredan el entorno del servidor, y con el del usuario correrían su `claude` real.
TM_DIR="$(mktemp -d /tmp/dtt.XXXXXX)"; export TMUX_TMPDIR="$TM_DIR"; unset TMUX TMUX_PANE
limpiar() {
  [ -n "$PANEL_PID" ] && kill "$PANEL_PID" 2>/dev/null
  tmux kill-server 2>/dev/null
  rm -rf "$T" "$TM_DIR"
}
trap limpiar EXIT
mkdir -p "$T/casa" "$T/proyectos" "$T/aux" "$DIXI_TOWER_HOME"

# Cliente HTTP con tiempo límite: web METODO PUERTO RUTA [cabeceras-json]
# Imprime: código, cabeceras (minúsculas, «k: v») y, tras una línea vacía, el cuerpo.
cat > "$T/aux/web.py" <<'PY'
import http.client, json, sys
metodo, puerto, ruta = sys.argv[1:4]
cab = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {}
c = http.client.HTTPConnection("127.0.0.1", int(puerto), timeout=8)
c.request(metodo, ruta, None, cab)
r = c.getresponse()
print(r.status)
for k, v in r.getheaders():
    print(f"{k.lower()}: {v}")
print()
print(r.read().decode())
PY
# Comprobaciones sobre el HTML de /xx/ (por stdin): check.py IDIOMA
cat > "$T/aux/check.py" <<'PY'
import json, os, re, sys
src = os.environ["SRC"]
idioma = sys.argv[1]
IDIOMAS = ("es", "en", "pt", "fr", "de")
doc = sys.stdin.read()
assert f'<html lang="{idioma}"' in doc, "falta <html lang>"
for i in IDIOMAS:
    assert re.search(rf'<link rel="alternate" hreflang="{i}" href="[^"]*/{i}/">', doc), f"falta hreflang {i}"
assert re.search(r'<link rel="alternate" hreflang="x-default" href="[^"]+">', doc), "falta x-default"
assert len(re.findall(r'<link rel="alternate" hreflang=', doc)) == 6, "debe haber 5 hreflang + x-default"
m = re.search(r"<details\b[^>]*data-selector-idioma[^>]*>(.*?)</details>", doc, re.S)
assert m, "falta <details data-selector-idioma>"
sel = m.group(1)
enlaces = re.findall(r"<a\b([^>]*)>(.*?)</a>", sel, re.S)
assert len(enlaces) == 5, f"el selector debe tener 5 enlaces, tiene {len(enlaces)}"
actuales = 0
for attrs, texto in enlaces:
    h = re.search(r'hreflang="(\w+)"', attrs)
    assert h and h.group(1) in IDIOMAS, attrs
    i = h.group(1)
    assert f'lang="{i}"' in attrs, f"falta lang en {i}"
    assert re.search(rf'href="/{i}/[^"]*"', attrs), f"href de {i}: {attrs}"
    endonimo = json.load(open(os.path.join(src, "locales", f"{i}.json"), encoding="utf-8"))["idioma_nombre"]
    assert endonimo in texto, f"endónimo de {i}: {texto!r} sin {endonimo!r}"
    if "aria-current" in attrs:
        assert i == idioma, f"aria-current en {i}, activo {idioma}"
        actuales += 1
assert actuales == 1, f"aria-current debe estar solo en el activo ({actuales})"
assert "<summary" in sel or "<summary" in m.group(0), "falta <summary>"
PY

echo "Panel en 5 idiomas"
P=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])")
python3 -B "$SRC/panel.py" "$P" >"$T/panel.log" 2>&1 &
PANEL_PID=$!
for _ in $(seq 1 40); do curl -s -m 1 "http://127.0.0.1:$P/es/lista" >/dev/null 2>&1 && break; sleep 0.25; done
curl -s -m 2 "http://127.0.0.1:$P/es/lista" >/dev/null 2>&1 || echo "  (el panel de prueba no arrancó: $(tail -n 2 "$T/panel.log" | tr '\n' ' '))"
web() { python3 "$T/aux/web.py" "$@"; }
cuerpo() { web "$@" | sed '1,/^$/d'; }

for i in es en pt fr de; do
  debe "/$i/ responde 200 con <html lang> y Content-Language: $i" \
    "r=\$(web GET $P /$i/) && [ \"\$(head -1 <<<\"\$r\")\" = 200 ] && grep -qi '^content-language: $i\$' <<<\"\$r\" && grep -q '<html lang=\"$i\"' <<<\"\$r\""
  debe "/$i/ tiene 5 hreflang + x-default y el selector compacto de 5 enlaces" \
    "cuerpo GET $P /$i/ | python3 -B '$T/aux/check.py' $i"
  debe "/$i/lista responde 200" "[ \"\$(web GET $P /$i/lista | head -1)\" = 200 ]"
done
debe "/it/ no existe (404)" "[ \"\$(web GET $P /it/ | head -1)\" = 404 ]"
debe "/ con Accept-Language fr-CA redirige (302) a /fr/" \
  "r=\$(web GET $P / '{\"Accept-Language\":\"fr-CA,fr;q=0.9\"}') && [ \"\$(head -1 <<<\"\$r\")\" = 302 ] && grep -qi '^location: /fr/\$' <<<\"\$r\""
debe "/ con pt-BR → /pt/ y de-AT → /de/" \
  "web GET $P / '{\"Accept-Language\":\"pt-BR\"}' | grep -qi '^location: /pt/\$' && web GET $P / '{\"Accept-Language\":\"de-AT\"}' | grep -qi '^location: /de/\$'"
debe "/ sin coincidencia (it-IT) sigue yendo a /es/" \
  "web GET $P / '{\"Accept-Language\":\"it-IT\"}' | grep -qi '^location: /es/\$'"

# X-Idioma: el idioma de los mensajes de la API; fuera de la lista cae a es.
t_xidioma() {
  local tk; tk="$(cat "$DIXI_TOWER_HOME/panel.token" 2>/dev/null)"
  python3 -B - "$P" "$tk" <<'PY'
import http.client, json, sys
puerto, tk = sys.argv[1:3]
def post(idioma):
    c = http.client.HTTPConnection("127.0.0.1", int(puerto), timeout=8)
    cab = {"X-Panel-Token": tk, "Origin": f"http://127.0.0.1:{puerto}", "X-Idioma": idioma, "Content-Type": "application/json"}
    c.request("POST", "/api/accion", json.dumps({"lanzar": True, "tarea": "libre", "instruccion": "x", "carpeta": "/no/existe/idiomas"}), cab)
    r = c.getresponse()
    return r.status, r.read().decode()
es = post("es"); xx = post("it"); fr = post("fr")
assert xx == es, f"X-Idioma it debe caer a es: {xx} != {es}"
assert fr != es, f"X-Idioma fr debe dar mensajes en fr: {fr}"
PY
}
debe "X-Idioma fuera de la lista cae a es; fr responde en fr" t_xidioma

# Con DIXI_TOWER_LANG=fr el agente usa worker-prompt.en.md (no existe worker-prompt.fr.md).
t_agente_fr() {
  mkdir -p "$T/wt" "$DIXI_TOWER_HOME/estado"
  printf '{"proyecto":"p","worktree":"%s","motor":"claude","base":"main"}' "$T/wt" > "$DIXI_TOWER_HOME/estado/ag-fr.json"
  [ ! -e "$SRC/worker-prompt.fr.md" ] || return 1
  (cd "$SRC" && DIXI_TOWER_LANG=fr python3 -B arranque.py ag-fr reanudar >/dev/null) || return 1
  cmp -s "$DIXI_TOWER_HOME/run/ag-fr.reglas.md" "$SRC/worker-prompt.en.md"
}
debe "DIXI_TOWER_LANG=fr: el agente recibe worker-prompt.en.md" t_agente_fr

echo
if [ "$fallos" -eq 0 ]; then echo "Todo pasó ($aciertos ok)."; else echo "$fallos prueba(s) fallaron, $aciertos ok."; fi
[ "$fallos" -eq 0 ]
