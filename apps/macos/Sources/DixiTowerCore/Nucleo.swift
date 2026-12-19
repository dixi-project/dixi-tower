// Lógica pura de la app de escritorio: dónde está `dixi-tower`, qué paso toca, el resumen del panel,
// sus direcciones y los textos. Sin AppKit, para probarla con `swift test`.
import Foundation

public enum Ubicador {
    /// Carpetas donde suelen quedar `dixi-tower`, uv y pipx. Una app abierta desde Finder no hereda el PATH del shell.
    public static func habituales(home: String) -> [String] {
        ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
    }

    static func carpetas(path: String?, home: String) -> [String] {
        let delPath = (path ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        var vistas = Set<String>()
        return (delPath + habituales(home: home)).filter { vistas.insert($0).inserted }
    }

    static func primero(_ nombre: String, path: String?, home: String, existe: (String) -> Bool) -> String? {
        carpetas(path: path, home: home).map { "\($0)/\(nombre)" }.first(where: existe)
    }

    public static func buscar(path: String?, home: String, existe: (String) -> Bool) -> String? {
        primero("dixi-tower", path: path, home: home, existe: existe)
    }

    /// Orden para instalar `dixi-tower` desde PyPI: uv si está, si no pipx.
    public static func instalador(path: String?, home: String, existe: (String) -> Bool) -> [String]? {
        if let uv = primero("uv", path: path, home: home, existe: existe) { return [uv, "tool", "install", "dixi-tower"] }
        if let pipx = primero("pipx", path: path, home: home, existe: existe) { return [pipx, "install", "dixi-tower"] }
        return nil
    }

    /// PATH para los procesos que lanza la app: el recibido, más las carpetas habituales, sin repetir.
    public static func pathCompleto(path: String?, home: String) -> String {
        carpetas(path: path, home: home).joined(separator: ":")
    }
}

public enum Paso: Equatable {
    case instalar, arrancar, mostrar

    public static func decidir(ejecutable: String?, panelResponde: Bool) -> Paso {
        if panelResponde { return .mostrar }
        return ejecutable == nil ? .instalar : .arrancar
    }
}

public struct Resumen: Decodable, Equatable {
    public struct Agente: Decodable, Equatable {
        public let agente: String
        public let apodo: String
        public var nombre: String { apodo.isEmpty ? agente : apodo }
    }

    public let teNecesita: Int
    public let total: Int
    public let agentes: [Agente]

    enum CodingKeys: String, CodingKey { case teNecesita = "te_necesita", total, agentes }

    public static func decodificar(_ datos: Data) -> Resumen? {
        try? JSONDecoder().decode(Resumen.self, from: datos)
    }

    /// Lo que se ve junto al ícono de la barra de menú: nada si nadie espera.
    public var tituloBarra: String { teNecesita > 0 ? String(teNecesita) : "" }
}

/// Avisos de los agentes que la torre entrega a la app mientras está abierta (`GET /api/avisos-app`).
public struct AvisoApp: Decodable, Equatable {
    public let agente: String
    public let titulo: String
    public let texto: String
}

public enum AvisosApp {
    /// Cabecera que exige el panel: una página web no puede añadirla sin una comprobación previa (CORS).
    public static let cabecera = "X-Dixi-App"

    struct Respuesta: Decodable { let avisos: [AvisoApp] }

    /// Avisos de la respuesta, sin los de agente inválido. Vacío si el JSON no sirve.
    public static func decodificar(_ datos: Data) -> [AvisoApp] {
        guard let r = try? JSONDecoder().decode(Respuesta.self, from: datos) else { return [] }
        return r.avisos.filter { agenteValido($0.agente) }
    }

    static func agenteValido(_ a: String) -> Bool {
        !a.isEmpty && a.range(of: #"^[\w.@-]+$"#, options: .regularExpression) != nil
    }

    /// Un aviso por agente: el nuevo reemplaza al anterior en el Centro de notificaciones.
    public static func identificador(_ agente: String) -> String { "agente-\(agente)" }
}

public enum PanelURL {
    public static let puerto = 4310
    static let base = "http://localhost:\(puerto)"

    public static func inicio(idioma: String) -> URL { URL(string: "\(base)/\(idioma)/")! }

    public static func agente(_ agente: String, idioma: String) -> URL {
        let id = agente.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? agente
        return URL(string: "\(base)/\(idioma)/#\(id)")!
    }

    /// Idioma de las páginas del panel: el primero de los preferidos que el panel tiene (es, en, pt, fr, de).
    public static func idioma(preferidos: [String]) -> String {
        preferidos.map { String($0.prefix(2)).lowercased() }.first { ["es", "en", "pt", "fr", "de"].contains($0) } ?? "en"
    }

    public static let salud = URL(string: "\(base)/api/salud")!
    public static let resumen = URL(string: "\(base)/api/resumen")!
    public static let avisosApp = URL(string: "\(base)/api/avisos-app")!
    public static let finAvisosApp = URL(string: "\(base)/api/avisos-app?fin=1")!

    /// Solo las páginas del panel se abren en la ventana; lo demás, en el navegador.
    public static func esDelPanel(_ url: URL) -> Bool {
        url.scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host ?? "") && url.port == puerto
    }
}

public struct Textos {
    let catalogo: [String: String]
    let respaldo: [String: String]

    public init(catalogo: [String: String], respaldo: [String: String]) {
        self.catalogo = catalogo
        self.respaldo = respaldo
    }

    /// es si el sistema prefiere español; si no, en.
    public static func idioma(preferidos: [String]) -> String {
        for p in preferidos {
            let i = String(p.prefix(2)).lowercased()
            if i == "es" { return "es" }
            if i == "en" { return "en" }
        }
        return "en"
    }

    /// Catálogos `locales/<idioma>.json` de una carpeta; respaldo en inglés.
    public static func cargar(carpeta: URL, idioma: String) -> Textos {
        func leer(_ i: String) -> [String: String] {
            guard let d = try? Data(contentsOf: carpeta.appendingPathComponent("\(i).json")),
                  let c = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
            return c
        }
        return Textos(catalogo: leer(idioma), respaldo: leer("en"))
    }

    public func t(_ clave: String, _ vars: [String: String] = [:]) -> String {
        var s = catalogo[clave] ?? respaldo[clave] ?? clave
        for (k, v) in vars { s = s.replacingOccurrences(of: "{\(k)}", with: v) }
        return s
    }
}
