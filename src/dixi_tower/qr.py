"""Código QR sin dependencias: lo justo para el enlace con el que se liga un celular.

Modo byte, nivel de corrección M y versiones 1 a 10 (hasta 213 bytes). `matriz(texto)` devuelve
las filas de módulos (1 = oscuro) y `svg(texto)` el dibujo. Sigue ISO/IEC 18004: datos, Reed-Solomon
por bloques, patrones fijos, las ocho máscaras con su penalización, y la información de formato y versión.
"""

# Por versión: (bloques, bytes de corrección por bloque) en el nivel M, y los centros de alineación.
BLOQUES = {1: (1, 10), 2: (1, 16), 3: (1, 26), 4: (2, 18), 5: (2, 24), 6: (4, 16), 7: (4, 18), 8: (4, 22), 9: (5, 22), 10: (5, 26)}
CENTROS = {1: (), 2: (6, 18), 3: (6, 22), 4: (6, 26), 5: (6, 30), 6: (6, 34), 7: (6, 22, 38), 8: (6, 24, 42), 9: (6, 26, 46), 10: (6, 28, 50)}
MASCARAS = (
    lambda x, y: (x + y) % 2 == 0, lambda x, y: y % 2 == 0, lambda x, y: x % 3 == 0, lambda x, y: (x + y) % 3 == 0,
    lambda x, y: (x // 3 + y // 2) % 2 == 0, lambda x, y: x * y % 2 + x * y % 3 == 0,
    lambda x, y: (x * y % 2 + x * y % 3) % 2 == 0, lambda x, y: ((x + y) % 2 + x * y % 3) % 2 == 0,
)
MAXIMO = 213

_EXP, _LOG = [0] * 510, [0] * 256
_v = 1
for _i in range(255):
    _EXP[_i] = _EXP[_i + 255] = _v
    _LOG[_v] = _i
    _v = (_v << 1) ^ (0x11D if _v & 0x80 else 0)


def _por(a, b):
    return _EXP[_LOG[a] + _LOG[b]] if a and b else 0


def _correccion(datos, n):
    """Los `n` bytes Reed-Solomon de un bloque: resto de dividir por el generador de grado n."""
    gen = [1]
    for i in range(n):
        gen = [(gen[j] if j < len(gen) else 0) ^ _por(gen[j - 1], _EXP[i]) if j else gen[0] for j in range(len(gen) + 1)]
    resto = [0] * n
    for b in datos:
        factor = b ^ resto[0]
        resto = resto[1:] + [0]
        for j in range(n):
            resto[j] ^= _por(gen[j + 1], factor)
    return resto


def _modulos_de_datos(version):
    n = 17 + 4 * version
    libres = n * n - 3 * 64 - 2 * 15 - 1 - 2 * (n - 16)          # buscadores, formato, módulo oscuro y sincronía
    k = len(CENTROS[version])
    if k:
        libres -= (k * k - 3) * 25 - (k - 2) * 2 * 5             # alineación, menos lo que pisa la sincronía
    return libres - (36 if version >= 7 else 0)


def _capacidad(version):
    bloques, ec = BLOQUES[version]
    return _modulos_de_datos(version) // 8 - bloques * ec


def _bch(valor, bits, gen):
    resto = valor
    for _ in range(bits):
        resto = (resto << 1) ^ ((resto >> (gen.bit_length() - 2)) * gen)
    return (valor << bits) | resto


def _palabras(datos, version):
    """Los bytes finales: cabecera, datos y relleno, repartidos en bloques con su corrección e intercalados."""
    cuenta = 8 if version < 10 else 16
    total = _capacidad(version)
    bits = "0100" + format(len(datos), f"0{cuenta}b") + "".join(format(b, "08b") for b in datos)
    bits += "0" * min(4, total * 8 - len(bits))
    bits += "0" * (-len(bits) % 8)
    cw = [int(bits[i:i + 8], 2) for i in range(0, len(bits), 8)]
    cw += [(0xEC, 0x11)[i % 2] for i in range(total - len(cw))]
    bloques, ec = BLOQUES[version]
    corto, largos = total // bloques, total % bloques
    partes, p = [], 0
    for j in range(bloques):
        largo = corto + (1 if j >= bloques - largos else 0)
        partes.append(cw[p:p + largo])
        p += largo
    correcciones = [_correccion(parte, ec) for parte in partes]
    salida = [parte[i] for i in range(corto + 1) for parte in partes if i < len(parte)]
    return salida + [c[i] for i in range(ec) for c in correcciones]


def _penalizacion(m):
    n = len(m)
    puntos = 0
    filas = m + [[m[y][x] for y in range(n)] for x in range(n)]
    for fila in filas:
        racha = 1
        for i in range(1, n):
            if fila[i] == fila[i - 1]:
                racha += 1
                continue
            puntos += racha - 2 if racha >= 5 else 0
            racha = 1
        puntos += racha - 2 if racha >= 5 else 0
        texto = "".join(map(str, fila))
        puntos += 40 * (texto.count("10111010000") + texto.count("00001011101"))
    for y in range(n - 1):
        for x in range(n - 1):
            if m[y][x] == m[y][x + 1] == m[y + 1][x] == m[y + 1][x + 1]:
                puntos += 3
    oscuros = sum(map(sum, m))
    return puntos + 10 * (abs(oscuros * 20 - n * n * 10) // (n * n))


def matriz(texto):
    """Filas de módulos (1 = oscuro) del QR de `texto`. ValueError si no cabe en la versión 10."""
    datos = texto.encode("utf-8") if isinstance(texto, str) else bytes(texto)
    if len(datos) > MAXIMO:
        raise ValueError(f"el texto no cabe en el código QR ({len(datos)} bytes; máximo {MAXIMO})")
    version = next(v for v in BLOQUES if len(datos) <= _capacidad(v) - (2 if v < 10 else 3))
    n = 17 + 4 * version
    m = [[0] * n for _ in range(n)]
    fijo = [[False] * n for _ in range(n)]

    def pon(x, y, valor):
        if 0 <= x < n and 0 <= y < n:
            m[y][x], fijo[y][x] = int(bool(valor)), True

    for i in range(n):                                             # sincronía
        pon(i, 6, i % 2 == 0)
        pon(6, i, i % 2 == 0)
    for cx, cy in ((3, 3), (n - 4, 3), (3, n - 4)):                # buscadores con su separador
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                pon(cx + dx, cy + dy, max(abs(dx), abs(dy)) not in (2, 4))
    centros = CENTROS[version]
    for cy in centros:                                             # alineación
        for cx in centros:
            if (cx, cy) not in ((6, 6), (6, centros[-1]), (centros[-1], 6)):
                for dy in range(-2, 3):
                    for dx in range(-2, 3):
                        pon(cx + dx, cy + dy, max(abs(dx), abs(dy)) != 1)

    def formato(mascara):
        bits = _bch(mascara, 10, 0x537) ^ 0x5412                   # nivel M = 00
        bit = lambda i: (bits >> i) & 1
        for i in range(6):
            pon(8, i, bit(i))
        pon(8, 7, bit(6)); pon(8, 8, bit(7)); pon(7, 8, bit(8))
        for i in range(9, 15):
            pon(14 - i, 8, bit(i))
        for i in range(8):
            pon(n - 1 - i, 8, bit(i))
        for i in range(8, 15):
            pon(8, n - 15 + i, bit(i))
        pon(8, n - 8, 1)                                           # módulo siempre oscuro

    formato(0)                                                     # reserva el sitio antes de colocar datos
    if version >= 7:
        bits = _bch(version, 12, 0x1F25)
        for i in range(18):
            pon(n - 11 + i % 3, i // 3, (bits >> i) & 1)
            pon(i // 3, n - 11 + i % 3, (bits >> i) & 1)

    palabras = _palabras(datos, version)
    flujo = [(b >> (7 - i)) & 1 for b in palabras for i in range(8)]
    p, x = 0, n - 1
    while x >= 1:                                                  # zigzag de dos columnas, de derecha a izquierda
        if x == 6:
            x = 5
        for paso in range(n):
            for xx in (x, x - 1):
                y = n - 1 - paso if (x + 1) & 2 == 0 else paso
                if not fijo[y][xx] and p < len(flujo):
                    m[y][xx] = flujo[p]
                    p += 1
        x -= 2

    mejor = None
    for mascara, regla in enumerate(MASCARAS):
        for y in range(n):
            for xx in range(n):
                if not fijo[y][xx] and regla(xx, y):
                    m[y][xx] ^= 1
        formato(mascara)
        puntos = _penalizacion(m)
        if mejor is None or puntos < mejor[0]:
            mejor = (puntos, [fila[:] for fila in m])
        for y in range(n):                                         # deshace la máscara para probar la siguiente
            for xx in range(n):
                if not fijo[y][xx] and regla(xx, y):
                    m[y][xx] ^= 1
    return mejor[1]


def svg(texto, borde=4):
    """El QR como SVG: fondo blanco, módulos negros y `borde` módulos de margen. Sin tamaño fijo: lo da quien lo muestra."""
    m = matriz(texto)
    lado = len(m) + 2 * borde
    trazo = "".join(f"M{x + borde},{y + borde}h1v1h-1z" for y, fila in enumerate(m) for x, c in enumerate(fila) if c)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {lado} {lado}" shape-rendering="crispEdges" role="img">'
            f'<rect width="{lado}" height="{lado}" fill="#fff"/><path d="{trazo}" fill="#000"/></svg>')
