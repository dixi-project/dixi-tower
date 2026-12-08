// Contrato del núcleo de la app de macOS (lógica pura, sin AppKit).
import XCTest
@testable import DixiTowerCore

final class UbicadorTests: XCTestCase {
    func testBuscaPrimeroEnElPath() {
        let r = Ubicador.buscar(path: "/a:/b", home: "/Users/x", existe: { $0 == "/b/dixi-tower" || $0 == "/Users/x/.local/bin/dixi-tower" })
        XCTAssertEqual(r, "/b/dixi-tower")
    }

    func testSinPathMiraLasCarpetasHabituales() {
        // Una app abierta desde Finder no hereda el PATH del shell
        let r = Ubicador.buscar(path: nil, home: "/Users/x", existe: { $0 == "/Users/x/.local/bin/dixi-tower" })
        XCTAssertEqual(r, "/Users/x/.local/bin/dixi-tower")
        XCTAssertEqual(Ubicador.buscar(path: "", home: "/h", existe: { $0 == "/opt/homebrew/bin/dixi-tower" }), "/opt/homebrew/bin/dixi-tower")
        XCTAssertEqual(Ubicador.buscar(path: "", home: "/h", existe: { $0 == "/usr/local/bin/dixi-tower" }), "/usr/local/bin/dixi-tower")
    }

    func testSinEjecutable() {
        XCTAssertNil(Ubicador.buscar(path: "/a", home: "/h", existe: { _ in false }))
    }

    func testInstaladorPrefiereUv() {
        XCTAssertEqual(Ubicador.instalador(path: "/a", home: "/h", existe: { $0 == "/a/uv" || $0 == "/a/pipx" }),
                       ["/a/uv", "tool", "install", "dixi-tower"])
        XCTAssertEqual(Ubicador.instalador(path: "/a", home: "/h", existe: { $0 == "/opt/homebrew/bin/pipx" }),
                       ["/opt/homebrew/bin/pipx", "install", "dixi-tower"])
        XCTAssertNil(Ubicador.instalador(path: "/a", home: "/h", existe: { _ in false }))
    }

    func testPathParaProcesosHijos() {
        // tmux, git y los motores viven fuera del PATH mínimo de launchd
        let p = Ubicador.pathCompleto(path: "/usr/bin:/bin", home: "/Users/x")
        let partes = p.split(separator: ":").map(String.init)
        XCTAssertEqual(partes.first, "/usr/bin")
        for c in ["/Users/x/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] { XCTAssertTrue(partes.contains(c), c) }
        XCTAssertEqual(Set(partes).count, partes.count, "sin repetidos")
    }
}

final class PasoTests: XCTestCase {
    func testDecide() {
        XCTAssertEqual(Paso.decidir(ejecutable: nil, panelResponde: false), .instalar)
        XCTAssertEqual(Paso.decidir(ejecutable: "/x/dixi-tower", panelResponde: false), .arrancar)
        XCTAssertEqual(Paso.decidir(ejecutable: "/x/dixi-tower", panelResponde: true), .mostrar)
        // Un panel que ya corre (por ejemplo desde el repositorio) se muestra aunque no haya ejecutable
        XCTAssertEqual(Paso.decidir(ejecutable: nil, panelResponde: true), .mostrar)
    }
}

final class ResumenTests: XCTestCase {
    func testDecodifica() throws {
        let json = #"{"te_necesita": 2, "total": 5, "agentes": [{"agente": "sys_SR22", "apodo": "SR22"}, {"agente": "sys_task", "apodo": ""}]}"#
        let r = try XCTUnwrap(Resumen.decodificar(Data(json.utf8)))
        XCTAssertEqual(r.teNecesita, 2)
        XCTAssertEqual(r.total, 5)
        XCTAssertEqual(r.agentes.map(\.nombre), ["SR22", "sys_task"])
        XCTAssertEqual(r.agentes.first?.agente, "sys_SR22")
        XCTAssertEqual(r.tituloBarra, "2")
    }

    func testSinNadieEsperandoNoMuestraNumero() throws {
        let r = try XCTUnwrap(Resumen.decodificar(Data(#"{"te_necesita": 0, "total": 3, "agentes": []}"#.utf8)))
        XCTAssertEqual(r.tituloBarra, "")
    }

    func testJsonRoto() {
        XCTAssertNil(Resumen.decodificar(Data("404".utf8)))
    }
}

final class PanelURLTests: XCTestCase {
    func testURLs() {
        XCTAssertEqual(PanelURL.inicio(idioma: "es").absoluteString, "http://localhost:4310/es/")
        XCTAssertEqual(PanelURL.agente("sys_SR22", idioma: "en").absoluteString, "http://localhost:4310/en/#sys_SR22")
        XCTAssertEqual(PanelURL.salud.absoluteString, "http://localhost:4310/api/salud")
        XCTAssertEqual(PanelURL.resumen.absoluteString, "http://localhost:4310/api/resumen")
    }

    func testSoloElPanelSeAbreDentro() {
        XCTAssertTrue(PanelURL.esDelPanel(URL(string: "http://localhost:4310/es/#x")!))
        XCTAssertTrue(PanelURL.esDelPanel(URL(string: "http://127.0.0.1:4310/api/salud")!))
        XCTAssertFalse(PanelURL.esDelPanel(URL(string: "https://github.com/dixi-project/dixi-tower/pull/1")!))
        XCTAssertFalse(PanelURL.esDelPanel(URL(string: "http://localhost:8080/")!))
    }
}

final class TextosTests: XCTestCase {
    func testIdioma() {
        XCTAssertEqual(Textos.idioma(preferidos: ["es-MX", "en-US"]), "es")
        XCTAssertEqual(Textos.idioma(preferidos: ["fr-FR", "en-GB"]), "en")
        XCTAssertEqual(Textos.idioma(preferidos: ["de"]), "en")
        XCTAssertEqual(Textos.idioma(preferidos: []), "en")
    }

    func testTextoConVariablesYRespaldo() {
        let t = Textos(catalogo: ["hola": "Hola, {nombre}"], respaldo: ["hola": "Hi, {nombre}", "solo_en": "Only"])
        XCTAssertEqual(t.t("hola", ["nombre": "Ana"]), "Hola, Ana")
        XCTAssertEqual(t.t("solo_en"), "Only")
        XCTAssertEqual(t.t("no_existe"), "no_existe")
    }
}
