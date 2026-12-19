// Avisos nativos: con permiso, la app recoge del panel los avisos de los agentes y los muestra con
// UserNotifications, con el ícono de Dixi Tower; el clic abre el agente en la ventana. Mientras la app
// los recoge, la torre no lanza terminal-notifier ni osascript. Sin permiso no consulta la cola, así
// que la torre sigue avisando como siempre.
import AppKit
import DixiTowerCore
import UserNotifications

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// UserNotifications solo funciona dentro de un .app, no con `swift run`.
    var avisosDisponibles: Bool { Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil }

    func prepararAvisos() {
        guard avisosDisponibles else { return }
        let centro = UNUserNotificationCenter.current()
        centro.delegate = self
        centro.requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Se llama con el resumen, cada 5 s. La consulta es también el latido que le dice a la torre que la app avisa.
    func pedirAvisos() {
        guard avisosDisponibles else { return }
        UNUserNotificationCenter.current().getNotificationSettings { ajustes in
            guard [.authorized, .provisional].contains(ajustes.authorizationStatus) else { return }
            Red.leer(Self.pedidoAvisos(PanelURL.avisosApp)) { [weak self] datos in
                guard let self, let datos else { return }
                AvisosApp.decodificar(datos).forEach(self.mostrarAviso)
            }
        }
    }

    static func pedidoAvisos(_ url: URL) -> URLRequest {
        var pedido = URLRequest(url: url, timeoutInterval: 2)
        pedido.setValue("1", forHTTPHeaderField: AvisosApp.cabecera)
        return pedido
    }

    func mostrarAviso(_ aviso: AvisoApp) {
        let contenido = UNMutableNotificationContent()
        contenido.title = aviso.titulo
        contenido.body = aviso.texto
        contenido.threadIdentifier = aviso.agente
        contenido.userInfo = ["agente": aviso.agente]
        let pedido = UNNotificationRequest(identifier: AvisosApp.identificador(aviso.agente), content: contenido, trigger: nil)
        UNUserNotificationCenter.current().add(pedido)
    }

    /// Al salir, la torre vuelve a avisar por su cuenta sin esperar a que caduque el latido.
    func applicationWillTerminate(_ aviso: Notification) {
        guard avisosDisponibles else { return }
        let listo = DispatchSemaphore(value: 0)
        Red.sesion.dataTask(with: Self.pedidoAvisos(PanelURL.finAvisosApp)) { _, _, _ in listo.signal() }.resume()
        _ = listo.wait(timeout: .now() + 1)
    }

    func userNotificationCenter(_ centro: UNUserNotificationCenter, willPresent aviso: UNNotification,
                                withCompletionHandler fin: @escaping (UNNotificationPresentationOptions) -> Void) {
        fin([.banner, .list])
    }

    func userNotificationCenter(_ centro: UNUserNotificationCenter, didReceive respuesta: UNNotificationResponse,
                                withCompletionHandler fin: @escaping () -> Void) {
        let agente = respuesta.notification.request.content.userInfo["agente"] as? String
        DispatchQueue.main.async {
            self.comenzar(agente: agente)
            fin()
        }
    }
}
