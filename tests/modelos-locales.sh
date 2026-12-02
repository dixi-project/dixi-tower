#!/usr/bin/env bash
# Modelos locales (Ollama y LM Studio) con Claude Code o Codex como motor.
#
# Contrato que fijan estas pruebas:
#   config     clave global `modelos_locales`: {nombre: {motor, proveedor, modelo, url?}}
#              motor en claude|codex; proveedor en ollama|lmstudio; url opcional y solo local
#              (http://localhost | 127.0.0.1 | [::1], sin usuario ni ruta); Codex solo con la url
#              por defecto del proveedor. Una entrada no válida se descarta entera.
#              config.modelos_locales(), config.validar_url_local(url), config.motor_base(motor)
#              y motores_disponibles() que los incluye. Un nombre ya usado por un motor propio
#              se queda con el motor propio.
#   límites    limite_alcanzado() es "" para un modelo local: no gasta la suscripción.
#   arranque   Claude Code: exporta ANTHROPIC_BASE_URL y ANTHROPIC_AUTH_TOKEN (ollama|lmstudio)
#              después de borrar las llaves, y pasa --model; conserva --settings (hooks).
#              Codex: --oss --local-provider <proveedor> -m <modelo>; reanuda la sesión por id.
#   panel      nombre «Claude Code · Ollama · modelo»; la ficha muestra el modelo y el texto
#              uso_local; el motor sale en los selectores.
#   auto       auto-continuar trata al modelo local como a su motor base.
#   doctor     lista cada modelo local con su servidor.
#
#   tests/modelos-locales.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-locales.XXXXXX")"
T="$(cd "$T" && pwd -P)"
export SRC T PYTHONPATH="$SRC" HOME="$T/casa" DIXI_TOWER_HOME="$T/datos" DIXI_TOWER_SESSION="dixi-tower-locales-$$" DIXI_TOWER_NOTIFY=0 LANG=en_US.UTF-8
unset DIXI_TOWER_PROJECTS DIXI_PROYECTOS_DIR DIXI_AGENTES_HOME DIXI_AGENTES_REGISTRO DIXI_TOWER_LANG LC_ALL LC_MESSAGES
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/casa" "$T/datos/estado" "$T/wt"

cd "$SRC" && python3 -B - <<'PY'
import json, os, subprocess, sys
T, SRC = os.environ["T"], os.environ["SRC"]
H = os.environ["DIXI_TOWER_HOME"]
fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1

json.dump({
    "motores": {"miagente": {"comando": "miagente {instruccion}"}},
    "modelos_locales": {
        "qwen": {"motor": "claude", "proveedor": "ollama", "modelo": "qwen3-coder:30b"},
        "glm-lms": {"motor": "claude", "proveedor": "lmstudio", "modelo": "glm-4.7-flash", "url": "http://127.0.0.1:4321/"},
        "oss": {"motor": "codex", "proveedor": "ollama", "modelo": "gpt-oss:20b"},
        "nube": {"motor": "claude", "proveedor": "ollama", "modelo": "x", "url": "https://api.example.com"},
        "codex-url": {"motor": "codex", "proveedor": "ollama", "modelo": "x", "url": "http://localhost:9999"},
        "raro": {"motor": "aider", "proveedor": "ollama", "modelo": "x"},
        "prov": {"motor": "claude", "proveedor": "openai", "modelo": "x"},
        "inyecta": {"motor": "claude", "proveedor": "ollama", "modelo": "q; touch PWNED"},
        "miagente": {"motor": "claude", "proveedor": "ollama", "modelo": "x"},
        "claude": {"motor": "claude", "proveedor": "ollama", "modelo": "x"},
        "Mal Nombre": {"motor": "claude", "proveedor": "ollama", "modelo": "x"},
    },
}, open(f"{H}/config.json", "w"))

import config
L = config.modelos_locales()
print("1. Configuración")
debe("solo quedan las entradas válidas", sorted(L) == ["glm-lms", "oss", "qwen"])
debe("url por defecto del proveedor", L["qwen"]["url"] == "http://localhost:11434" and L["oss"]["url"] == "http://localhost:11434")
debe("url local propia, sin barra final", L["glm-lms"]["url"] == "http://127.0.0.1:4321")
v = config.validar_url_local
debe("validar_url_local acepta localhost, 127.0.0.1 y [::1]",
     v("http://localhost:11434") == "http://localhost:11434" and v("http://127.0.0.1:1234/") == "http://127.0.0.1:1234"
     and v("http://[::1]:1234") == "http://[::1]:1234")
debe("validar_url_local rechaza nube, https remoto, usuario, rutas y trucos de nombre",
     all(v(u) is None for u in ("https://api.example.com", "http://user:pw@localhost:11434", "http://localhost.evil.com:1",
                                "http://localhost:11434/v1", "ftp://localhost:1", "localhost:11434", "", None, 5,
                                "http://0.0.0.0:11434", "http://10.0.0.2:11434")))
debe("motores_disponibles incluye los locales y el propio",
     all(m in config.motores_disponibles() for m in ("claude", "codex", "miagente", "qwen", "glm-lms", "oss")))
debe("un nombre de motor propio se queda con el propio", config.motor_base("miagente") is None)
debe("motor_base", config.motor_base("claude") == "claude" and config.motor_base("codex") == "codex"
     and config.motor_base("qwen") == "claude" and config.motor_base("oss") == "codex" and config.motor_base("nada") is None)
config.guardar_global({"tope_revision": 1})
debe("guardar la configuración no borra los modelos locales", "qwen" in config.modelos_locales())

print("2. Límites")
os.makedirs(f"{H}/uso", exist_ok=True)
for ag, motor in (("ag-qwen", "qwen"), ("ag-cl", "claude")):
    json.dump({"proyecto": "p", "worktree": f"{T}/wt", "base": "main",
               "config": {"motor": motor, "limites": {"semana": 10, "sesion": 10}}}, open(f"{H}/estado/{ag}.json", "w"))
    json.dump({"motor": "claude", "semana": 99, "sesion": 99}, open(f"{H}/uso/{ag}.json", "w"))
debe("un modelo local no aplica los límites de la suscripción", config.limite_alcanzado("ag-qwen") == "")
debe("Claude Code con la suscripción sí", config.limite_alcanzado("ag-cl") != "")

print("3. Arranque")
open(f"{T}/prompt.md", "w").write("haz algo")
def arrancar(ag, motor, modo="inicial", extra=None):
    d = {"proyecto": "p", "worktree": f"{T}/wt", "base": "main", "config": {"motor": motor}}
    d.update(extra or {})
    json.dump(d, open(f"{H}/estado/{ag}.json", "w"))
    args = ["python3", "-B", "arranque.py", ag, modo] + ([f"{T}/prompt.md"] if modo == "inicial" else [])
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode:
        print(r.stderr)
        return ""
    return open(r.stdout.strip(), encoding="utf-8").read()

s = arrancar("a1", "qwen")
lin = s.splitlines()
i_unset = next((i for i, l in enumerate(lin) if l.startswith("unset ANTHROPIC_API_KEY")), -1)
i_base = next((i for i, l in enumerate(lin) if "ANTHROPIC_BASE_URL=" in l), -1)
debe("Claude Code + Ollama: borra las llaves y luego apunta a Ollama", 0 <= i_unset < i_base
     and "ANTHROPIC_BASE_URL=http://localhost:11434" in lin[i_base] and "ANTHROPIC_AUTH_TOKEN=ollama" in lin[i_base])
debe("Claude Code + Ollama: --model y los hooks de la torre", "exec claude " in s and "--model qwen3-coder:30b" in s
     and "worker-settings.json" in s and "DIXI_AGENTE_MOTOR=qwen" in s)
s = arrancar("a2", "glm-lms")
debe("Claude Code + LM Studio: su url y su token", "ANTHROPIC_BASE_URL=http://127.0.0.1:4321" in s
     and "ANTHROPIC_AUTH_TOKEN=lmstudio" in s and "--model glm-4.7-flash" in s)
s = arrancar("a3", "oss")
debe("Codex + Ollama: --oss --local-provider ollama -m", "exec codex " in s and "--oss" in s
     and "--local-provider ollama" in s and "-m gpt-oss:20b" in s and "ANTHROPIC_BASE_URL" not in s
     and "unset ANTHROPIC_API_KEY" in s)
s = arrancar("a4", "oss", "reanudar", {"session_id": "0123abcd-0000-1111-2222-333344445555", "motor_sesion": "codex"})
debe("Codex local reanuda su sesión por id", "exec codex resume" in s and "0123abcd-0000-1111-2222-333344445555" in s
     and "--last" not in s and "--oss" in s)
s = arrancar("a5", "claude")
debe("Claude Code con la suscripción no cambia", "ANTHROPIC_BASE_URL" not in s and "--model" not in s)
s = arrancar("a6", "qwen", "reanudar", {"session_id": "0123abcd-0000-1111-2222-333344445555", "motor_sesion": "qwen"})
debe("Claude Code local reanuda con --model", "--resume 0123abcd-0000-1111-2222-333344445555" in s and "--model qwen3-coder:30b" in s)

print("4. Panel")
import panel
t = panel.CAT["es"]
debe("nombre del motor local", panel.nombre_motor(t, "qwen") == "Claude Code · Ollama · qwen3-coder:30b"
     and panel.nombre_motor(t, "glm-lms") == "Claude Code · LM Studio · glm-4.7-flash"
     and panel.nombre_motor(t, "oss") == "Codex · Ollama · gpt-oss:20b")
debe("modelo del agente local: el configurado", panel.modelo_de("ag-qwen", "qwen") == "qwen3-coder:30b")
debe("uso_local en los 5 idiomas", all(panel.CAT[i].get("uso_local") for i in ("es", "en", "pt", "fr", "de")))
h = panel.pagina("es")
debe("el motor local sale en los selectores", 'value="qwen"' in h and "Claude Code · Ollama · qwen3-coder:30b" in h)

print("5. Auto-continuar")
import auto
est = {"config": {"motor": "qwen"}, "fin_turno": {"ts": 10, "marca": "sigo"}}
r = auto.decidir(est, {"activo": True, "max": 3, "espera": 45}, {}, None, 100, 0, "")
debe("un modelo local no se descarta por motor", r != ("nada", "motor"))
debe("la pantalla de un Codex local se lee como Codex", auto._pantalla_libre("❯ \n", "oss") == "pantalla")

print("6. Doctor")
r = subprocess.run(["python3", "-B", "doctor.py"], capture_output=True, text=True)
debe("doctor lista los modelos locales", "qwen" in r.stdout and "oss" in r.stdout and "glm-lms" in r.stdout)

debe("nada ejecutó el modelo inyectado", not os.path.exists(f"{SRC}/PWNED") and not os.path.exists(f"{T}/wt/PWNED"))
print()
print("Todo pasó." if not fallos else f"{fallos} fallos.")
sys.exit(1 if fallos else 0)
PY
