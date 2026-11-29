#!/usr/bin/env bash
# Pruebas del modelo de cada agente en la lista y la ficha, y de la densidad de la lista.
#
# Todo ocurre en una carpeta temporal: HOME, datos y sesión tmux (inexistente) son
# propios. No abre sesiones de modelo ni el panel HTTP: llama a barra.py,
# codex-notify.py, panel.estado_codex(), panel.lista(), panel.ficha() y panel.pagina().
#
# Contrato que fijan estas pruebas:
#   uso/<agente>.json       gana "motor": "claude"|"codex" junto a "modelo"
#   lista (por agente)      <span class="n"> <span class="s"> <span class="m"> <span class="t">;
#                           .m = «Motor · Modelo» (sin modelo: solo «Motor»)
#   ficha                   <dt>Modelo</dt> tras «Motor»; sin dato: <span class="tenue"> con
#                           modelo_pendiente (Claude/Codex) o modelo_no_disponible (motor propio)
#   densidad                <button id="densidad" aria-pressed> en .controles; localStorage torre.densidad;
#                           clase `comodo` en el <aside> (compacto por defecto)
#   claves i18n             modelo, modelo_pendiente, modelo_no_disponible, densidad,
#                           densidad_compacta, densidad_comoda
#
#   tests/modelo.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-modelo.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export T SRC PYTHONPATH="$SRC"
export HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" CODEX_HOME="$T/codex" DIXI_TOWER_SESSION="dixi-tower-modelo-inexistente-$$"
export DIXI_TOWER_NOTIFY=0
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES DIXI_AGENTE_ID DIXI_AGENTE_PROYECTO
export LANG=en_US.UTF-8
fallos=0 aciertos=0
ok()   { echo "  ok   $1"; aciertos=$((aciertos + 1)); }
mal()  { echo "  FAIL $1"; fallos=$((fallos + 1)); }
debe() {
  local salida
  if salida="$(eval "$2" 2>&1)"; then ok "$1"
  else mal "$1"; [ -n "$salida" ] && printf '%s\n' "$salida" | tail -n 4 | cut -c1-220 | sed 's/^/         | /'; fi
  return 0
}
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/datos/uso" "$T/codex" "$T/aux"
export USO="$DIXI_TOWER_HOME/uso"

# Agentes: a (Claude), b (Codex), c (motor propio «miagente»).
cat > "$T/aux/prep.py" <<'PY'
import json, os, time
h = os.environ["DIXI_TOWER_HOME"]
for ag, motor in (("a", "claude"), ("b", "codex"), ("c", "miagente")):
    json.dump({"proyecto": "p" + ag, "estado": "en_pausa", "actualizado": time.time(), "titulo": "Titulo " + ag,
               "config": {"motor": motor}}, open(f"{h}/estado/{ag}.json", "w"))
json.dump({"motores": {"miagente": {"comando": "miagente {instruccion}"}}}, open(f"{h}/config.json", "w"))
PY
python3 -B "$T/aux/prep.py"

py() { PYTHONPATH="$T/aux:$SRC" python3 -B "$@"; }

# Utilidad común de los comprobadores.
cat > "$T/aux/comun.py" <<'PY'
import json, os, re, sys
import panel
USO = os.path.join(os.environ["DIXI_TOWER_HOME"], "uso")
def poner(ag, **d):
    json.dump(d, open(f"{USO}/{ag}.json", "w"))
def leer(ag):
    return json.load(open(f"{USO}/{ag}.json"))
def quitar(ag):
    try: os.remove(f"{USO}/{ag}.json")
    except OSError: pass
def fila(h, nombre):
    m = re.search(r"<dt>" + re.escape(nombre) + r"</dt><dd>(.*?)</dd>", h, re.S)
    return None if m is None else m.group(1)
def item(h, ag):
    m = re.search(r'<button[^>]*data-p="' + re.escape(ag) + r'"[^>]*>.*?</button>', h, re.S)
    assert m, f"no hay fila de {ag} en la lista"
    return m.group(0)
def clase(it, c):
    m = re.search(r'<span class="' + c + r'"[^>]*>(.*?)</span>', it, re.S)
    assert m, f"la fila no tiene span.{c}: {it[:200]}"
    return m.group(1)
PY

echo "1. barra.py (Claude Code)"
STATUS='{"model":{"id":"claude-fable-5-2","display_name":"Fable 5.2"},"rate_limits":{"seven_day":{"used_percentage":12},"five_hour":{"used_percentage":3}}}'
cat > "$T/aux/t_barra.py" <<'PY'
import sys
from comun import *
esp = sys.argv[1]
d = leer("a")
assert d.get("modelo") == esp, f"modelo={d.get('modelo')!r}, esperado {esp!r}"
assert d.get("motor") == "claude", f"motor={d.get('motor')!r}"
assert d.get("semana") == 12 and d.get("sesion") == 3, f"se perdió el uso: {d}"
PY
debe "barra.py con display_name guarda modelo y motor=claude (agente por DIXI_AGENTE_ID)" \
  'rm -f "$USO/a.json"; printf %s "$STATUS" | DIXI_AGENTE_ID=a DIXI_AGENTES_HOME="$DIXI_TOWER_HOME" python3 -B "$SRC/hooks/barra.py" && py "$T/aux/t_barra.py" "Fable 5.2"'
debe "barra.py sin display_name usa el id del modelo" \
  'rm -f "$USO/a.json"; printf %s "{\"model\":{\"id\":\"claude-fable-5-2\"},\"rate_limits\":{\"seven_day\":{\"used_percentage\":12},\"five_hour\":{\"used_percentage\":3}}}" | DIXI_AGENTE_ID=a DIXI_AGENTES_HOME="$DIXI_TOWER_HOME" python3 -B "$SRC/hooks/barra.py" && py "$T/aux/t_barra.py" claude-fable-5-2'

echo "2. Lista y ficha (Claude Code)"
cat > "$T/aux/t_lista.py" <<'PY'
from comun import *
quitar("a")
poner("a", modelo="Fable 5.2", motor="claude")
for i in ("es", "en"):
    t = panel.CAT[i]
    h = panel.lista(i)
    it = item(h, "a")
    m = clase(it, "m")
    assert m == "Claude Code · Fable 5.2", f"[{i}] .m={m!r}"
    for c in ("n", "s", "t"):
        clase(it, c)
    assert "fable 5.2" in re.search(r'data-busca="([^"]*)"', it).group(1), f"[{i}] data-busca sin el modelo"
    f = panel.ficha(i, "a")
    assert fila(f, t["modelo"]) == "Fable 5.2", f"[{i}] ficha Modelo={fila(f, t['modelo'])!r}"
    assert f.index(f"<dt>{t['motor']}</dt>") < f.index(f"<dt>{t['modelo']}</dt>"), f"[{i}] «Modelo» debe ir tras «Motor»"
# prefijo «Claude » fuera, y tope de 32 caracteres
poner("a", modelo="Claude Opus 5.5", motor="claude")
assert clase(item(panel.lista("es"), "a"), "m") == "Claude Code · Opus 5.5", "no quita el prefijo Claude"
poner("a", modelo="M" * 36, motor="claude")
m = clase(item(panel.lista("es"), "a"), "m")
assert "M" * 32 in m and "M" * 33 not in m, f"no trunca a 32: {m!r}"
# sin clave motor se asume claude
poner("a", modelo="Fable 5.2")
assert clase(item(panel.lista("en"), "a"), "m") == "Claude Code · Fable 5.2", "sin motor debe asumir claude"
PY
debe "lista es/en: «Claude Code · Fable 5.2» en span.m, data-busca y ficha con fila Modelo tras Motor" 'cd "$SRC" && py "$T/aux/t_lista.py"'

echo "3. estado_codex"
PIE='gpt-5.5 · Ready · 5h 90% left · weekly 70% left'
cat > "$T/aux/t_codex.py" <<'PY'
from comun import *
quitar("b")
est, _ = panel.estado_codex("b", "hola\n" + "gpt-5.5 · Ready · 5h 90% left · weekly 70% left")
assert est == "en_pausa", f"estado={est!r}"
d = leer("b")
assert d.get("modelo") == "gpt-5.5", f"modelo={d.get('modelo')!r}"
assert d.get("motor") == "codex", f"motor={d.get('motor')!r}"
assert d.get("semana") == 30 and d.get("sesion") == 10, f"uso={d}"
# segunda llamada, sin uso ni modelo en el pie: no borra nada
panel.estado_codex("b", "› hazlo\nReady")
d = leer("b")
assert d.get("modelo") == "gpt-5.5" and d.get("semana") == 30 and d.get("sesion") == 10, f"se perdió: {d}"
# «Ready» o un porcentaje nunca son un modelo
panel.estado_codex("b", "Ready · 5h 50% left")
d = leer("b")
assert d.get("modelo") == "gpt-5.5", f"modelo={d.get('modelo')!r}"
assert d.get("sesion") == 50 and d.get("semana") == 30, f"uso={d}"
panel.estado_codex("b", "50% · Working · 5h 40% left")
assert leer("b").get("modelo") == "gpt-5.5", "aceptó un porcentaje como modelo"
# un modelo nuevo reemplaza al anterior
panel.estado_codex("b", "gpt-5.5-codex · Working · 5h 40% left · weekly 60% left")
d = leer("b")
assert d.get("modelo") == "gpt-5.5-codex" and d.get("semana") == 40, f"{d}"
# conserva claves ajenas (p. ej. las de codex-notify) y no deja temporales
poner("b", modelo="x", motor="codex", ajena="queda")
panel.estado_codex("b", "gpt-5.5 · Ready · 5h 90% left")
assert leer("b").get("ajena") == "queda", "borró claves ajenas"
assert not [f for f in os.listdir(USO) if f.endswith(".tmp")], "dejó archivos .tmp"
PY
debe "estado_codex guarda modelo y motor, conserva semana/sesion, no pierde el modelo ni claves ajenas" 'cd "$SRC" && py "$T/aux/t_codex.py"'

echo "4. codex-notify.py (respaldo desde el historial de Codex)"
mkdir -p "$CODEX_HOME/sessions/2026/11/28"
printf '%s\n' \
  '{"timestamp":"2026-11-28T10:00:00Z","type":"turn_context","payload":{"model":"gpt-5.4","cwd":"/x"}}' \
  '{"timestamp":"2026-11-28T10:01:00Z","type":"event_msg","payload":{"type":"agent_message"}}' \
  '{"timestamp":"2026-11-28T10:02:00Z","type":"turn_context","payload":{"model":"gpt-5.5","cwd":"/x"}}' \
  > "$CODEX_HOME/sessions/2026/11/28/rollout-x-hilo123.jsonl"
EVENTO='{"type":"agent-turn-complete","thread-id":"hilo123","last-assistant-message":"hecho"}'
notify() { python3 -B "$SRC/hooks/codex-notify.py" b "$DIXI_TOWER_HOME" "$EVENTO"; }
cat > "$T/aux/t_notify.py" <<'PY'
import sys
from comun import *
d = leer("b")
assert d.get("modelo") == sys.argv[1], f"modelo={d.get('modelo')!r}, esperado {sys.argv[1]!r}"
assert d.get("motor") == "codex", f"motor={d.get('motor')!r}"
assert d.get("semana") == 30, f"perdió el uso: {d}"
PY
debe "sin modelo del pie, toma el último turn_context.model del rollout del hilo (y conserva el uso)" \
  'echo "{\"semana\":30,\"sesion\":10,\"motor\":\"codex\"}" > "$USO/b.json"; notify && py "$T/aux/t_notify.py" gpt-5.5'
debe "si el pie ya dio modelo, el respaldo no lo pisa" \
  'echo "{\"semana\":30,\"sesion\":10,\"motor\":\"codex\",\"modelo\":\"gpt-5.5-codex\"}" > "$USO/b.json"; notify && py "$T/aux/t_notify.py" gpt-5.5-codex'
debe "sin archivo de uso previo, el respaldo lo crea con modelo y motor" \
  'rm -f "$USO/b.json"; notify && python3 -B -c "import json,os; d=json.load(open(os.environ[\"USO\"]+\"/b.json\")); assert d[\"modelo\"]==\"gpt-5.5\" and d[\"motor\"]==\"codex\", d"'

echo "5. Motor distinto, motor propio, HTML"
cat > "$T/aux/t_motores.py" <<'PY'
from comun import *
# uso de Codex en un agente Claude: se ignora el modelo
poner("a", modelo="gpt-5.5", motor="codex")
for i in ("es", "en"):
    t = panel.CAT[i]
    it = item(panel.lista(i), "a")
    assert clase(it, "m") == "Claude Code", f"[{i}] .m={clase(it, 'm')!r}"
    assert "gpt-5.5" not in it, f"[{i}] mostró un modelo de otro motor"
    f = panel.ficha(i, "a")
    assert "gpt-5.5" not in f, f"[{i}] ficha con modelo de otro motor"
    assert fila(f, t["modelo"]) and t["modelo_pendiente"] in fila(f, t["modelo"]) and 'class="tenue"' in fila(f, t["modelo"]), f"[{i}] ficha: {fila(f, t['modelo'])!r}"
# uso de Claude en un agente Codex
poner("b", modelo="Fable 5.2", motor="claude")
assert "Fable" not in panel.lista("es").split('data-p="b"')[1].split("</button>")[0], "mostró un modelo de Claude en Codex"
# Codex sin dato: pendiente; con dato: modelo
quitar("b")
assert panel.CAT["es"]["modelo_pendiente"] in fila(panel.ficha("es", "b"), "Modelo")
poner("b", modelo="gpt-5.5", motor="codex")
assert clase(item(panel.lista("en"), "b"), "m") == "Codex · gpt-5.5"
assert fila(panel.ficha("en", "b"), "Model") == "gpt-5.5"
# motor propio: sin modelo aunque haya uso
poner("c", modelo="Fable 5.2", motor="claude")
for i in ("es", "en"):
    t = panel.CAT[i]
    assert "Fable" not in item(panel.lista(i), "c"), f"[{i}] modelo en motor propio"
    v = fila(panel.ficha(i, "c"), t["modelo"])
    assert v and t["modelo_no_disponible"] in v and "Fable" not in v, f"[{i}] ficha motor propio: {v!r}"
PY
debe "motor del uso distinto al del agente: sin modelo (pendiente); Codex con modelo; motor propio: modelo_no_disponible" 'cd "$SRC" && py "$T/aux/t_motores.py"'
cat > "$T/aux/t_xss.py" <<'PY'
from comun import *
for malo in ('<b>x', '<script>alert(1)</script>', '"><img src=x onerror=1>'):
    for ag, mo in (("a", "claude"), ("b", "codex")):
        poner(ag, modelo=malo, motor=mo)
    for i in ("es", "en"):
        for nombre, h in (("lista", panel.lista(i)), ("ficha a", panel.ficha(i, "a")), ("ficha b", panel.ficha(i, "b")), ("página", panel.pagina(i))):
            for crudo in ("<b>x", "<script>alert(1)", "<img src=x"):
                assert crudo not in h, f"[{i}] {nombre}: «{crudo}» sin escapar"
PY
debe "un modelo con HTML nunca sale sin escapar (lista, ficha, página)" 'cd "$SRC" && py "$T/aux/t_xss.py"'

echo "6. Catálogos"
cat > "$T/aux/t_cat.py" <<'PY'
import panel
es, en = set(panel.CAT["es"]), set(panel.CAT["en"])
assert es == en, f"claves distintas: {sorted(es ^ en)}"
nuevas = ("modelo", "modelo_pendiente", "modelo_no_disponible", "densidad", "densidad_compacta", "densidad_comoda")
faltan = [k for k in nuevas if k not in es]
assert not faltan, f"faltan claves: {faltan}"
assert panel.CAT["es"]["modelo"] == "Modelo" and panel.CAT["en"]["modelo"] == "Model"
for i in ("es", "en"):
    for k in nuevas:
        assert panel.CAT[i][k].strip(), f"[{i}] {k} vacía"
PY
debe "claves nuevas en es y en, mismas claves en ambos catálogos" 'cd "$SRC" && py "$T/aux/t_cat.py"'

echo "7. Densidad de la lista"
cat > "$T/aux/t_densidad.py" <<'PY'
import re
from html import escape as html_escape
import panel
for i in ("es", "en"):
    t = panel.CAT[i]
    h = panel.pagina(i)
    ctl = h.split('class="controles"', 1)[1].split('id="lado"', 1)[0]
    m = re.search(r'<button[^>]*id="densidad"[^>]*>', ctl)
    assert m, f"[{i}] no hay <button id=densidad> en .controles"
    assert 'type="button"' in m.group(0) and 'aria-pressed="false"' in m.group(0), f"[{i}] {m.group(0)}"
    for k in ("densidad_compacta", "densidad_comoda"):
        assert html_escape(t[k]) in h, f"[{i}] falta el texto {k}"
    aside = re.search(r"<aside[^>]*>", h).group(0)
    assert "comodo" not in aside, f"[{i}] el aside no debe nacer cómodo: {aside}"
    assert 'id="lado"' in h and not re.search(r'<[^>]*id="lado"[^>]*comodo', h), f"[{i}] la clase no va en #lado"
assert "torre.densidad" in panel.JS, "JS sin localStorage torre.densidad"
assert "comodo" in panel.JS and "densidad" in panel.JS and "aria-pressed" in panel.JS
assert ".comodo" in panel.CSS, "CSS sin .comodo"
assert "grid-template-areas" in panel.CSS, "CSS sin grid-template-areas"
for c in (".n", ".s", ".m", ".t"):
    assert c in panel.CSS, f"CSS sin {c}"
assert "focus-visible" in panel.CSS
PY
debe "interruptor #densidad (aria-pressed), torre.densidad en el JS, CSS compacto por defecto y .comodo" 'cd "$SRC" && py "$T/aux/t_densidad.py"'

echo
echo "$aciertos ok, $fallos con fallos"
[ "$fallos" -eq 0 ]
