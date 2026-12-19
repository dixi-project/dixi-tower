// La app: comprueba el panel, lo arranca como servicio si hace falta (o guía la instalación de
// `dixi-tower`), lo muestra en una ventana y pone en la barra de menú cuántos agentes te necesitan.
// Los avisos de los agentes salen de la app mientras está abierta (Avisos.swift).
// Cerrar la ventana no detiene el panel: es un servicio de launchd.
import AppKit
import DixiTowerCore
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    lazy var path = Ubicador.pathCompleto(path: ProcessInfo.processInfo.environment["PATH"], home: home)
    let idioma = Textos.idioma(preferidos: Locale.preferredLanguages)
    lazy var textos: Textos = {
        let carpeta = Bundle.main.resourceURL?.appendingPathComponent("locales")
            ?? URL(fileURLWithPath: "Resources/locales")
        return Textos.cargar(carpeta: carpeta, idioma: idioma)
    }()

    var ventana: NSWindow?
    var web: WKWebView?
    var barra: NSStatusItem?
    var reloj: Timer?
    var resumen: Resumen?

    func t(_ clave: String, _ vars: [String: String] = [:]) -> String { textos.t(clave, vars) }

    // MARK: - Ciclo de vida

    func applicationDidFinishLaunching(_ aviso: Notification) {
        NSApp.mainMenu = MenuPrincipal.crear(t: t, recargar: #selector(recargar), destino: self)
        barra = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let boton = barra?.button {
            boton.image = NSImage(systemSymbolName: "building.columns", accessibilityDescription: "Dixi Tower")
            boton.image?.isTemplate = true
            boton.imagePosition = .imageLeading
        }
        actualizarMenuBarra()
        prepararAvisos()
        reloj = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.pedirResumen()
            self?.pedirAvisos()
        }
        comenzar()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { comenzar() }
        return true
    }

    // MARK: - Pasos

    func ejecutable() -> String? {
        Ubicador.buscar(path: path, home: home) { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func comenzar(agente: String? = nil) {
        Red.responde(PanelURL.salud) { [weak self] vivo in
            guard let self else { return }
            switch Paso.decidir(ejecutable: self.ejecutable(), panelResponde: vivo) {
            case .mostrar: self.mostrarPanel(agente: agente)
            case .arrancar: self.arrancar()
            case .instalar: self.mostrarInstalar()
            }
        }
    }

    func arrancar() {
        guard let exe = ejecutable() else { return mostrarInstalar() }
        mostrar(Pantallas.mensaje(titulo: t("arrancando"), texto: t("arrancando_texto"), botones: []))
        Proceso.correr([exe, "servicio", "instalar"], path: path) { [weak self] _, _ in
            self?.esperarPanel(intentos: 30)
        }
    }

    func esperarPanel(intentos: Int) {
        Red.responde(PanelURL.salud) { [weak self] vivo in
            guard let self else { return }
            if vivo { return self.mostrarPanel() }
            if intentos <= 0 { return self.mostrarDiagnostico() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.esperarPanel(intentos: intentos - 1) }
        }
    }

    func mostrarDiagnostico() {
        guard let exe = ejecutable() else { return mostrarInstalar() }
        Proceso.correr([exe, "doctor"], path: path) { [weak self] _, salida in
            guard let self else { return }
            self.mostrar(Pantallas.mensaje(titulo: self.t("no_arranca"), texto: self.t("no_arranca_texto"), detalle: salida,
                                           botones: [(self.t("reintentar"), { [weak self] in self?.comenzar() })]))
        }
    }

    func mostrarInstalar() {
        let instalador = Ubicador.instalador(path: path, home: home) { FileManager.default.isExecutableFile(atPath: $0) }
        var botones: [(String, () -> Void)] = []
        if let orden = instalador {
            botones.append((t("instalar"), { [weak self] in self?.instalar(orden) }))
        }
        botones.append((t("guia"), { NSWorkspace.shared.open(URL(string: "https://github.com/dixi-project/dixi-tower#readme")!) }))
        botones.append((t("reintentar"), { [weak self] in self?.comenzar() }))
        let texto = t("falta_texto") + "\n\n" + (instalador == nil ? t("sin_instalador") : t("con_instalador"))
        mostrar(Pantallas.mensaje(titulo: t("falta_titulo"), texto: texto, botones: botones))
    }

    func instalar(_ orden: [String]) {
        mostrar(Pantallas.mensaje(titulo: t("instalando"), texto: orden.joined(separator: " "), botones: []))
        Proceso.correr(orden, path: path) { [weak self] estado, salida in
            guard let self else { return }
            if estado == 0 { return self.comenzar() }
            self.mostrar(Pantallas.mensaje(titulo: self.t("instalar_fallo"), texto: orden.joined(separator: " "), detalle: salida,
                                           botones: [(self.t("reintentar"), { [weak self] in self?.comenzar() })]))
        }
    }

    // MARK: - Ventana

    func ventanaPrincipal() -> NSWindow {
        if let v = ventana { return v }
        let v = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        v.title = "Dixi Tower"
        v.minSize = NSSize(width: 720, height: 480)
        v.isReleasedWhenClosed = false
        v.center()
        v.setFrameAutosaveName("DixiTowerPanel")
        ventana = v
        return v
    }

    func mostrar(_ vista: NSView) {
        let v = ventanaPrincipal()
        if !(vista is WKWebView) { web = nil }
        v.contentView = vista
        v.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func mostrarPanel(agente: String? = nil) {
        let i = PanelURL.idioma(preferidos: Locale.preferredLanguages)
        let url = agente.map { PanelURL.agente($0, idioma: i) } ?? PanelURL.inicio(idioma: i)
        if let w = web {
            w.load(URLRequest(url: url))
            return mostrar(w)
        }
        let w = Navegador.crear(t: t)
        web = w
        w.load(URLRequest(url: url))
        mostrar(w)
    }

    @objc func recargar() { web?.reload() }

    // MARK: - Barra de menú

    func pedirResumen() {
        Red.leer(PanelURL.resumen) { [weak self] datos in
            self?.resumen = datos.flatMap(Resumen.decodificar)
            self?.actualizarMenuBarra()
        }
    }

    func actualizarMenuBarra() {
        barra?.button?.title = resumen?.tituloBarra ?? ""
        let menu = NSMenu()
        if let r = resumen {
            menu.addItem(NSMenuItem(title: r.teNecesita > 0 ? t("te_necesitan", ["n": String(r.teNecesita)]) : t("nadie_espera"),
                                    action: nil, keyEquivalent: ""))
            for a in r.agentes {
                let item = NSMenuItem(title: a.nombre, action: #selector(abrirAgente(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = a.agente
                item.indentationLevel = 1
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        for (clave, accion) in [("abrir_panel", #selector(abrirPanel)), ("reiniciar_panel", #selector(reiniciarPanel))] {
            let item = NSMenuItem(title: t(clave), action: accion, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: t("salir"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        barra?.menu = menu
    }

    @objc func abrirAgente(_ item: NSMenuItem) { comenzar(agente: item.representedObject as? String) }

    @objc func abrirPanel() { comenzar() }

    @objc func reiniciarPanel() {
        guard let exe = ejecutable() else { return mostrarInstalar() }
        mostrar(Pantallas.mensaje(titulo: t("arrancando"), texto: t("arrancando_texto"), botones: []))
        Proceso.correr([exe, "servicio", "reiniciar"], path: path) { [weak self] _, _ in self?.esperarPanel(intentos: 30) }
    }
}
