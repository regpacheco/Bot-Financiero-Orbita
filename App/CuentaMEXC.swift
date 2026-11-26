import Foundation

struct CuentaMEXC {
    let identificador = UUID().uuidString

    struct Balance: Decodable, Identifiable {
        var id: String { asset }
        let asset: String
        let free: String
    }

    struct Orden: Decodable {
        let orderId: String

        private enum CodingKeys: String, CodingKey { case orderId }

        init(from decoder: Decoder) throws {
            let campos = try decoder.container(keyedBy: CodingKeys.self)
            orderId = try CuentaMEXC.leerID(campos, clave: .orderId)
        }
    }

    struct OrdenHistorial: Decodable, Identifiable {
        let orden: Orden
        let symbol: String
        let side: String
        let status: String
        let executedQty: String
        let time: Int64

        var id: String { orden.orderId }
        var fecha: Date { Date(timeIntervalSince1970: Double(time) / 1_000) }

        private enum CodingKeys: String, CodingKey { case symbol, side, status, executedQty, time }

        init(from decoder: Decoder) throws {
            orden = try Orden(from: decoder)
            let campos = try decoder.container(keyedBy: CodingKeys.self)
            symbol = try campos.decode(String.self, forKey: .symbol)
            side = try campos.decode(String.self, forKey: .side)
            status = try campos.decode(String.self, forKey: .status)
            executedQty = try campos.decode(String.self, forKey: .executedQty)
            time = try campos.decode(Int64.self, forKey: .time)
        }
    }

    private static func leerID<Clave: CodingKey>(_ campos: KeyedDecodingContainer<Clave>, clave: Clave) throws -> String {
        if let texto = try? campos.decode(String.self, forKey: clave) { return texto }
        return String(try campos.decode(UInt64.self, forKey: clave))
    }

    func historial(par: String) async throws -> [OrdenHistorial] {
        try Self.validarSimboloHistorial(par)
        let fin = Int64(Date().timeIntervalSince1970 * 1_000)
        let inicio = fin - 7 * Modelo.dia + 60_000
        let datos = try await solicitar("allOrders", parametros: [("symbol", par), ("startTime", String(inicio)),
                                                                   ("endTime", String(fin)), ("limit", "1000")])
        return try JSONDecoder().decode([OrdenHistorial].self, from: datos).sorted {
            $0.time == $1.time ? $0.id > $1.id : $0.time > $1.time
        }
    }

    func saldos() async throws -> [Balance] {
        struct Respuesta: Decodable { let balances: [Balance] }
        let datos = try await solicitar("account")
        return try JSONDecoder().decode(Respuesta.self, from: datos).balances
    }

    func solicitar(_ ruta: String, parametros: [(String, String)] = []) async throws -> Data {
        let entorno = ProcessInfo.processInfo.environment
        guard let token = entorno["BRIDGE_TOKEN"],
              let puerto = Int(entorno["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(puerto) else {
            throw ErrorProyecto.datos("Abre Órbita con el lanzador PAPER para consultar la cuenta.")
        }
        var destino = URLComponents()
        destino.scheme = "http"
        destino.host = "127.0.0.1"
        destino.port = puerto
        destino.path = "/mexc-read/" + ruta
        if !parametros.isEmpty { destino.queryItems = parametros.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let url = destino.url else { throw ErrorProyecto.datos("Consulta MEXC inválida.") }
        var solicitud = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        solicitud.httpMethod = "GET"
        solicitud.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (datos, respuesta) = try await URLSession.shared.data(for: solicitud)
        guard let http = respuesta as? HTTPURLResponse else {
            throw ErrorProyecto.datos("Respuesta inesperada de MEXC.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let error = try? JSONSerialization.jsonObject(with: datos) as? [String: Any]
            if let mensaje = error?["error"] as? String { throw ErrorProyecto.datos(mensaje) }
            let codigo = error?["code"].map(String.init(describing:)) ?? String(http.statusCode)
            throw ErrorProyecto.datos("MEXC respondió con el código \(codigo).")
        }
        return datos
    }
}
