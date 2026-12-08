// Dibuja el ícono de la app a partir del SVG del panel: fondo claro redondeado, como los íconos de macOS,
// con el logotipo dentro. Uso: swift icono.swift <favicon.svg> <carpeta.iconset>
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let logo = NSImage(contentsOf: URL(fileURLWithPath: args[1])) else {
    FileHandle.standardError.write("uso: icono.swift <favicon.svg> <carpeta.iconset>\n".data(using: .utf8)!)
    exit(1)
}
let salida = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)

func png(_ lado: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: lado, pixelsHigh: lado, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let l = CGFloat(lado)
    // Rejilla de íconos de macOS: el cuadrado ocupa ~80 % del lienzo
    let caja = NSRect(x: l * 0.1, y: l * 0.1, width: l * 0.8, height: l * 0.8)
    NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
    NSBezierPath(roundedRect: caja, xRadius: l * 0.18, yRadius: l * 0.18).fill()
    logo.draw(in: caja.insetBy(dx: l * 0.12, dy: l * 0.12))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for escala in [1, 2] {
        let nombre = escala == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let datos = png(base * escala) else { exit(1) }
        try datos.write(to: salida.appendingPathComponent(nombre))
    }
}
