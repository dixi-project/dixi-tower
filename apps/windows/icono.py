"""Empaqueta PNG en un .ico (formato con PNG dentro, Windows Vista o posterior).

Uso: python3 apps/windows/icono.py salida.ico 16.png 32.png 48.png 256.png

Los PNG salen de apps/macos/scripts/icono.swift (el mismo favicon.svg que usan las apps de
macOS y Linux). El .ico resultante se guarda en el repositorio: la máquina Windows de la
Release no necesita generarlo.
"""
import struct
import sys


def tamano_png(datos):
    if datos[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("no es un PNG")
    return struct.unpack(">II", datos[16:24])


def empaquetar(pngs):
    pngs = sorted(pngs, key=lambda d: tamano_png(d)[0])
    cabecera = struct.pack("<HHH", 0, 1, len(pngs))
    entradas, cuerpo = b"", b""
    desplazamiento = 6 + 16 * len(pngs)
    for d in pngs:
        ancho, alto = tamano_png(d)
        entradas += struct.pack("<BBBBHHII", ancho % 256, alto % 256, 0, 0, 1, 32, len(d),
                                desplazamiento + len(cuerpo))
        cuerpo += d
    return cabecera + entradas + cuerpo


if __name__ == "__main__":
    salida, *entradas = sys.argv[1:]
    with open(salida, "wb") as f:
        f.write(empaquetar([open(p, "rb").read() for p in entradas]))
