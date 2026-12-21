#!/usr/bin/env bash
# Release: la app de macOS se construye en una máquina macOS Intel (macos-15-intel).
#
# Las máquinas macOS arm64 de GitHub (macos-latest) a veces no tienen capacidad: el trabajo de la
# Release se canceló dos veces con la 0.5.11 sin que GitHub le asignara máquina. La app sigue siendo
# universal (arm64 + x86_64): build.sh compila las dos arquitecturas en cualquiera de las dos.
#
# Contrato que fijan estas pruebas:
#   release.yml  app-macos corre en macos-15-intel y compila la app universal (sin DIXI_MACOS_ARCHS
#                que la limite a una arquitectura).
#   build.sh     por defecto compila «arm64 x86_64».
#
#   tests/release-macos-intel.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fallos=0
if ! python3 -c 'import yaml' 2>/dev/null; then
  echo "  (omitido: falta PyYAML; en ubuntu-latest viene instalado)"; exit 0
fi
python3 - "$AQUI/.github/workflows/release.yml" <<'PY' || fallos=$((fallos + 1))
import sys, yaml
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
j = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]["app-macos"]
debe("app-macos corre en macos-15-intel", j.get("runs-on") == "macos-15-intel")
envs = [str((s.get("env") or {}).get("DIXI_MACOS_ARCHS", "")) for s in j.get("steps", [])] + [str((j.get("env") or {}).get("DIXI_MACOS_ARCHS", ""))]
debe("no limita la app a una arquitectura", not any(envs))
sys.exit(1 if f else 0)
PY
if grep -q 'ARCHS="${DIXI_MACOS_ARCHS:-arm64 x86_64}"' "$AQUI/apps/macos/build.sh"; then
  echo "  ok   build.sh compila arm64 y x86_64 por defecto"
else
  echo "  FAIL build.sh compila arm64 y x86_64 por defecto"; fallos=$((fallos + 1))
fi
if [ "$fallos" -eq 0 ]; then echo "Todo pasó."; else echo "$fallos bloque(s) fallaron."; exit 1; fi
