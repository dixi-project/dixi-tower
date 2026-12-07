// Punto de entrada de la app de escritorio de Dixi Tower para macOS.
import AppKit

let app = NSApplication.shared
let delegado = AppDelegate()
app.delegate = delegado
app.setActivationPolicy(.regular)
app.run()
