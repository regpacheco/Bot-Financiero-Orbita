import CryptoKit
import Foundation
import OSLog

actor PuenteSenales {
    static let compartido = PuenteSenales()
    private let log = Logger(subsystem: "com.example.orbita.mac", category: "PuenteSenales")

    struct Mensaje: Encodable, Sendable {
        let id: String
        let symbol: String
        let action: String
        let confidence: Double
        let price: Double
        let timestamp: Double
        let paper_quantity: Double
    }

    static func cambios(anterior: Cartera, actual: Cartera, precios: [String: Double]) -> [Mensaje] {
        let abiertas = actual.posiciones.filter { posicion in
            !anterior.posiciones.contains { $0.par == posicion.par && $0.fecha == posicion.fecha }
        }
        let cerradas = anterior.posiciones.filter { posicion in
            !actual.posiciones.contains { $0.par == posicion.par && $0.fecha == posicion.fecha }
        }
        let ahora = Date.now.timeIntervalSince1970
        func mensaje(_ posicion: Cartera.Posicion, accion: String) -> Mensaje? {
            guard let precio = precios[posicion.par], precio.isFinite, precio > 0,
                  posicion.unidades.isFinite, posicion.unidades > 0 else { return nil }
            let origen = "\(posicion.par):\(posicion.fecha.timeIntervalSince1970):\(accion)"
            let id = SHA256.hash(data: Data(origen.utf8)).map { String(format: "%02x", $0) }.joined()
            return Mensaje(id: id, symbol: posicion.par, action: accion,
                           confidence: 1, price: precio, timestamp: ahora, paper_quantity: posicion.unidades)
        }
        return cerradas.compactMap { mensaje($0, accion: "SELL") }
             + abiertas.compactMap { mensaje($0, accion: "BUY") }
    }

    func publicar(_ mensajes: [Mensaje]) async {
        let entorno = ProcessInfo.processInfo.environment
        guard let token = entorno["BRIDGE_TOKEN"], token.utf8.count >= 24,
              let puerto = Int(entorno["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(puerto),
              let url = URL(string: "http://127.0.0.1:\(puerto)/signals") else { return }

        for mensaje in mensajes {
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = try? JSONEncoder().encode(mensaje)
            guard request.httpBody != nil else { continue }
            for intento in 0..<3 {
                do {
                    let (_, response) = try await URLSession.shared.data(for: request)
                    if let http = response as? HTTPURLResponse {
                        if (200..<300).contains(http.statusCode) { break }
                        log.notice("Puente respondió HTTP \(http.statusCode, privacy: .public)")
                        if http.statusCode < 500 { break }
                    }
                } catch {
                    log.notice("Puente local sin respuesta")
                }
                if intento < 2 {
                    do { try await Task.sleep(for: .milliseconds(300 * (1 << intento))) }
                    catch { return }
                }
            }
        }
    }
}
