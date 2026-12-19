// Piezas de apoyo de la app: red local, procesos, pantallas de mensaje, la vista web y el menú principal.
import AppKit
import DixiTowerCore
import WebKit

enum Red {
    static let sesion: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Datos de una ruta del panel, en el hilo principal (nil si no responde 200).
    static func leer(_ url: URL, _ listo: @escaping (Data?) -> Void) {
        leer(URLRequest(url: url), listo)
    }

    static func leer(_ pedido: URLRequest, _ listo: @escaping (Data?) -> Void) {
        sesion.dataTask(with: pedido) { datos, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { listo(ok ? datos : nil) }
        }.resume()
    }

    static func responde(_ url: URL, _ listo: @escaping (Bool) -> Void) {
        leer(url) { listo($0 != nil) }
    }
}

enum Proceso {
    /// Corre una orden con el PATH completo y devuelve el código y la salida (stdout y stderr) en el hilo principal.
    static func correr(_ orden: [String], path: String, _ listo: @escaping (Int32, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: orden[0])
            p.arguments = Array(orden.dropFirst())
            var entorno = ProcessInfo.processInfo.environment
            entorno["PATH"] = path
            p.environment = entorno
            let tubo = Pipe()
            p.standardOutput = tubo
            p.standardError = tubo
            var estado: Int32 = 127
            var salida = ""
            do {
                try p.run()
                let datos = tubo.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                estado = p.terminationStatus
                salida = String(decoding: datos, as: UTF8.self)
            } catch {
                salida = error.localizedDescription
            }
            DispatchQueue.main.async { listo(estado, salida) }
        }
    }
}

/// Botón que llama a un cierre.
final class BotonAccion: NSButton {
    var accion: () -> Void = {}

    convenience init(titulo: String, accion: @escaping () -> Void) {
        self.init(title: titulo, target: nil, action: nil)
        self.accion = accion
        target = self
        self.action = #selector(pulsar)
        bezelStyle = .rounded
    }

    @objc func pulsar() { accion() }
}

enum Pantallas {
    /// Pantalla de mensaje: título, texto, detalle opcional en monoespaciada (p. ej. `dixi-tower doctor`) y botones.
    static func mensaje(titulo: String, texto: String, detalle: String? = nil, botones: [(String, () -> Void)]) -> NSView {
        let pila = NSStackView()
        pila.orientation = .vertical
        pila.alignment = .leading
        pila.spacing = 14
        pila.edgeInsets = NSEdgeInsets(top: 40, left: 48, bottom: 40, right: 48)

        let cab = NSTextField(labelWithString: titulo)
        cab.font = .systemFont(ofSize: 22, weight: .semibold)
        pila.addArrangedSubview(cab)

        let cuerpo = NSTextField(wrappingLabelWithString: texto)
        cuerpo.font = .systemFont(ofSize: 14)
        cuerpo.preferredMaxLayoutWidth = 640
        pila.addArrangedSubview(cuerpo)

        if botones.isEmpty {
            let giro = NSProgressIndicator()
            giro.style = .spinning
            giro.controlSize = .small
            giro.startAnimation(nil)
            pila.addArrangedSubview(giro)
        }

        if let detalle, !detalle.isEmpty {
            let marco = NSScrollView()
            marco.hasVerticalScroller = true
            marco.borderType = .bezelBorder
            let tv = NSTextView()
            tv.isEditable = false
            tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            tv.string = detalle
            tv.autoresizingMask = [.width]
            marco.documentView = tv
            marco.translatesAutoresizingMaskIntoConstraints = false
            marco.heightAnchor.constraint(equalToConstant: 280).isActive = true
            marco.widthAnchor.constraint(equalToConstant: 640).isActive = true
            pila.addArrangedSubview(marco)
        }

        if !botones.isEmpty {
            let fila = NSStackView(views: botones.map { BotonAccion(titulo: $0.0, accion: $0.1) })
            fila.spacing = 10
            pila.addArrangedSubview(fila)
        }
        return pila
    }
}

/// La vista web del panel: los diálogos de JavaScript (confirmar, avisar, preguntar), elegir archivos para
/// adjuntar y los enlaces de fuera, que se abren en el navegador del sistema.
final class Navegador: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let compartido = Navegador()
    var t: (String, [String: String]) -> String = { c, _ in c }

    static func crear(t: @escaping (String, [String: String]) -> String) -> WKWebView {
        compartido.t = t
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: conf)
        w.navigationDelegate = compartido
        w.uiDelegate = compartido
        w.allowsBackForwardNavigationGestures = false
        w.setValue(false, forKey: "drawsBackground")
        return w
    }

    func webView(_ w: WKWebView, decidePolicyFor accion: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = accion.request.url else { return decisionHandler(.cancel) }
        if PanelURL.esDelPanel(url) || ["about", "blob", "data"].contains(url.scheme ?? "") { return decisionHandler(.allow) }
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    // Registro para diagnosticar (Consola.app o `log show --predicate 'process == "DixiTower"'`)
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        NSLog("Dixi Tower: panel cargado %@ (%@)", w.url?.absoluteString ?? "", w.title ?? "")
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        NSLog("Dixi Tower: el panel no cargó: %@", e.localizedDescription)
    }

    // window.open / target=_blank: fuera, al navegador; del panel, en la misma ventana
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for accion: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = accion.request.url {
            if PanelURL.esDelPanel(url) { w.load(accion.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = m
        a.addButton(withTitle: t("aceptar", [:]))
        a.runModal()
        completionHandler()
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = m
        a.addButton(withTitle: t("aceptar", [:]))
        a.addButton(withTitle: t("cancelar", [:]))
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?,
                 initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert()
        a.messageText = p
        let campo = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        campo.stringValue = defaultText ?? ""
        a.accessoryView = campo
        a.addButton(withTitle: t("aceptar", [:]))
        a.addButton(withTitle: t("cancelar", [:]))
        completionHandler(a.runModal() == .alertFirstButtonReturn ? campo.stringValue : nil)
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        panel.prompt = t("elegir", [:])
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }
}

enum MenuPrincipal {
    /// Menú de la app con Edición: sin él, ⌘C, ⌘V y ⌘A no llegan a la vista web.
    static func crear(t: (String, [String: String]) -> String, recargar: Selector, destino: AnyObject) -> NSMenu {
        func tx(_ c: String) -> String { t(c, [:]) }
        let principal = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: tx("acerca"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: tx("ocultar"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: tx("salir"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edicion = NSMenu(title: tx("menu_editar"))
        edicion.addItem(withTitle: tx("deshacer"), action: Selector(("undo:")), keyEquivalent: "z")
        edicion.addItem(withTitle: tx("rehacer"), action: Selector(("redo:")), keyEquivalent: "Z")
        edicion.addItem(.separator())
        edicion.addItem(withTitle: tx("cortar"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edicion.addItem(withTitle: tx("copiar"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edicion.addItem(withTitle: tx("pegar"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edicion.addItem(withTitle: tx("seleccionar_todo"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let ver = NSMenu(title: tx("menu_ver"))
        let r = ver.addItem(withTitle: tx("recargar"), action: recargar, keyEquivalent: "r")
        r.target = destino

        let ventana = NSMenu(title: tx("menu_ventana"))
        ventana.addItem(withTitle: tx("minimizar"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        ventana.addItem(withTitle: tx("cerrar"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        for sub in [app, edicion, ver, ventana] {
            let item = NSMenuItem()
            item.submenu = sub
            principal.addItem(item)
        }
        NSApp.windowsMenu = ventana
        return principal
    }
}
