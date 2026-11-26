import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum Mercado {
    static let pares = """
    BTC ETH SOL XRP BNB DOGE ADA TRX AVAX LINK DOT BCH LTC NEAR UNI ATOM
    ETC XLM HBAR DASH QNT FET TIA ARB OP AAVE LDO ALGO VET PEPE SHIB BONK
    INJ GRT IMX SAND MANA CRV COMP ZEC
    """.split(whereSeparator: \.isWhitespace).map { String($0) + "USDT" }

    static func descargar() async throws -> [String: [Vela]] {
        let ahora = Int64(Date().timeIntervalSince1970 * 1000)
        let ultimaFecha = ahora / Modelo.dia * Modelo.dia - Modelo.dia
        var mercado: [String: [Vela]] = [:]
        for par in pares {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "api.mexc.com"
            url.path = "/api/v3/klines"
            url.queryItems = [
                URLQueryItem(name: "symbol", value: par),
                URLQueryItem(name: "interval", value: "1d"),
                URLQueryItem(name: "limit", value: "241"),
                URLQueryItem(name: "endTime", value: String(ultimaFecha + Modelo.dia - 1))
            ]
            guard let destino = url.url else { throw ErrorProyecto.datos("URL inválida para \(par).") }
            var request = URLRequest(url: destino)
            request.timeoutInterval = 15
            let datos: Data
            let respuesta: URLResponse
            do {
                (datos, respuesta) = try await URLSession.shared.data(for: request)
            } catch {
                throw ErrorProyecto.datos("\(par) · \(error.localizedDescription)")
            }
            let json = try? JSONSerialization.jsonObject(with: datos)
            guard let http = respuesta as? HTTPURLResponse, http.statusCode == 200,
                  let filas = json as? [[Any]] else {
                let detalle = json as? [String: Any]
                let codigo = detalle?["code"].map(String.init(describing:)) ?? String((respuesta as? HTTPURLResponse)?.statusCode ?? 0)
                if codigo == "-1121" {
                    try await Task.sleep(for: .milliseconds(110))
                    continue
                }
                let mensaje = detalle?["msg"] as? String ?? "Respuesta inesperada de MEXC"
                throw ErrorProyecto.datos("\(par) · \(mensaje) · Código \(codigo)")
            }
            func numero(_ valor: Any) -> Double? {
                if let cadena = valor as? String { return Double(cadena) }
                return (valor as? NSNumber)?.doubleValue
            }
            var porFecha: [Int64: Vela] = [:]
            for f in filas {
                guard f.count >= 7, let fecha = f[0] as? NSNumber,
                      let apertura = numero(f[1]), apertura.isFinite, apertura > 0,
                      let cierre = numero(f[4]), cierre.isFinite, cierre > 0,
                      let maximo = numero(f[2]), maximo.isFinite, maximo >= max(apertura, cierre),
                      let minimo = numero(f[3]), minimo.isFinite, minimo > 0, minimo <= min(apertura, cierre),
                      let volumen = numero(f[5]), volumen.isFinite, volumen >= 0,
                      fecha.int64Value <= ultimaFecha, fecha.int64Value % Modelo.dia == 0 else { continue }
                porFecha[fecha.int64Value] = Vela(inicio: fecha.int64Value, apertura: apertura, cierre: cierre,
                                                 volumen: volumen, maximo: maximo, minimo: minimo)
            }
            var fecha = ultimaFecha
            var serie: [Vela] = []
            while let vela = porFecha[fecha] {
                serie.append(vela)
                fecha -= Modelo.dia
            }
            if serie.count >= 100 {
                mercado[par] = Array(serie.reversed())
            }
            try await Task.sleep(for: .milliseconds(110))
        }
        guard let minimo = mercado.values.map(\.count).min() else {
            throw ErrorProyecto.datos("MEXC no devolvió pares con al menos 100 velas diarias consecutivas.")
        }
        return mercado.mapValues { Array($0.suffix(minimo)) }
    }

    static func precios() async throws -> [String: Double] {
        struct Cotizacion: Decodable {
            let symbol: String
            let price: String
        }
        let url = URL(string: "https://api.mexc.com/api/v3/ticker/price")!
        let (data, respuesta) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
        guard let http = respuesta as? HTTPURLResponse, http.statusCode == 200 else {
            throw ErrorProyecto.datos("MEXC no devolvió cotizaciones spot.")
        }
        let activos = Set(pares)
        let cotizaciones = try JSONDecoder().decode([Cotizacion].self, from: data)
        var precios: [String: Double] = [:]
        for fila in cotizaciones where activos.contains(fila.symbol) {
            if let precio = Double(fila.price), precio.isFinite, precio > 0 { precios[fila.symbol] = precio }
        }
        guard !precios.isEmpty else { throw ErrorProyecto.datos("MEXC no devolvió precios para los pares de Órbita.") }
        return precios
    }

    static func ejemplo(paso: Int = 0) -> [String: [Vela]] {
        let inicio: Int64 = 1_735_689_600_000
        return Dictionary(uniqueKeysWithValues: pares.enumerated().map { indice, par in
            var precio = Double(indice + 10)
            let velas = (0..<(240 + paso)).map { i in
                let fase = Double(i) * 0.43 + Double(indice) * 0.61
                let cambio = sin(fase) * 0.018 + sin(fase * 2.4) * 0.008
                let apertura = precio
                precio *= 1 + cambio
                return Vela(inicio: inicio + Int64(i) * Modelo.dia, apertura: apertura,
                            cierre: precio, volumen: 5000 + 2000 * cos(fase),
                            maximo: max(apertura, precio) * 1.002, minimo: min(apertura, precio) * 0.998)
            }
            return (par, velas)
        })
    }
}
