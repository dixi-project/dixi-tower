#!/usr/bin/env bash
# Autónoma sin esperas: esperar a que la persona integre no es una pregunta, y lo que la
# barrera no bloquea lo corre el agente (también fuera de su worktree) en vez de pasárselo.
#
# Contrato que fijan estas pruebas:
#   worker-prompt.autonoma(.en).md   con un PR abierto y solo pendiente de integrar, el turno
#             cierra con [[dixi:terminado]] (no con [[dixi:pregunta]]) y no pide «avísame»;
#             reinstalar desde el repo, reiniciar un servicio local y `git pull --ff-only` los
#             corre el agente; solo entrega comandos prohibidos por su barrera o que necesitan
#             a la persona (firma, contraseña, aprobación en una web).
#   arranque  esas reglas llegan al agente lanzado en Autónoma.
#
#   tests/autonoma-sin-esperas.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${DIXI_TOWER_SRC:-$AQUI/src/dixi_tower}"
export SRC
python3 -B - <<'PY'
import os, re, sys
SRC = os.environ["SRC"]
fallos = 0
def debe(nombre, cond):
    global fallos
    print(("  ok   " if cond else "  FAIL ") + nombre)
    fallos += 0 if cond else 1
CASOS = {
    "worker-prompt.autonoma.md": (r"integr", r"avis", r"--ff-only", r"reinstal", r"reinici", r"firma"),
    "worker-prompt.autonoma.en.md": (r"merge", r"let you know|tell you|notify", r"--ff-only", r"reinstall", r"restart", r"signature"),
}
for nombre, (integrar, avisar, pull, reinstalar, reiniciar, firma) in CASOS.items():
    texto = open(os.path.join(SRC, nombre), encoding="utf-8").read()
    parrafos = [p for p in re.split(r"\n(?=- \*\*)", texto)]
    espera = [p for p in parrafos if re.search(integrar, p, re.I) and "[[dixi:terminado]]" in p]
    debe(f"{nombre}: solo falta integrar → [[dixi:terminado]]", bool(espera))
    debe(f"{nombre}: no pide que le avisen", bool(espera) and re.search(avisar, espera[0], re.I) is not None)
    locales = [p for p in parrafos if re.search(pull, p) and re.search(reinstalar, p, re.I) and re.search(reiniciar, p, re.I)]
    debe(f"{nombre}: reinstalar, reiniciar y pull --ff-only los corre el agente", bool(locales))
    debe(f"{nombre}: solo entrega lo que necesita a la persona (firma…)", bool(locales) and re.search(firma, locales[0], re.I) is not None)
sys.path.insert(0, SRC)
fuente = open(os.path.join(SRC, "arranque.py"), encoding="utf-8").read()
debe("arranque añade worker-prompt.autonoma en Autónoma", 'reglas_de("worker-prompt.autonoma")' in fuente)
sys.exit(1 if fallos else 0)
PY
