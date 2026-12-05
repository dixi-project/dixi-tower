#!/usr/bin/env bash
# Decide qué versión publica release.yml y, al integrar una versión nueva en main, crea su etiqueta.
#
#   etiqueta empujada (v*)        → publica si coincide con __version__; si no, error.
#   push a main, etiqueta existe  → no publica (el commit no cambió la versión).
#   push a main, etiqueta nueva   → crea la etiqueta anotada v<versión> en ese commit, la empuja y publica.
#
# Escribe etiqueta=… y publicar=true|false en $GITHUB_OUTPUT. Lo prueba tests/release-automatica.sh.
set -euo pipefail
version="$(sed -n 's/^__version__ = "\(.*\)"$/\1/p' src/dixi_tower/__init__.py)"
if [ -z "$version" ]; then
  echo "::error::No encontré __version__ en src/dixi_tower/__init__.py."
  exit 1
fi
etiqueta="v$version"
echo "etiqueta=$etiqueta" >> "$GITHUB_OUTPUT"

if [ "${GITHUB_REF_TYPE:-}" = "tag" ]; then
  if [ "$etiqueta" != "${GITHUB_REF_NAME:-}" ]; then
    echo "::error::La etiqueta ${GITHUB_REF_NAME:-} no coincide con la versión del paquete ($version)."
    exit 1
  fi
  echo "Etiqueta $etiqueta empujada a mano: se publica."
  echo "publicar=true" >> "$GITHUB_OUTPUT"
  exit 0
fi

git fetch -q --tags origin
if git rev-parse -q --verify "refs/tags/$etiqueta" >/dev/null; then
  echo "La versión $version ya tiene su etiqueta ($etiqueta): nada que publicar."
  echo "publicar=false" >> "$GITHUB_OUTPUT"
  exit 0
fi

git tag -a "$etiqueta" -m "Dixi Tower $version"
git push -q origin "refs/tags/$etiqueta"
echo "Versión nueva $version: etiqueta $etiqueta creada en $(git rev-parse --short HEAD)."
echo "publicar=true" >> "$GITHUB_OUTPUT"
