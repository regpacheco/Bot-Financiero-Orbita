import SwiftUI

struct MercadoPolymarket: Decodable, Identifiable, Sendable {
    let id: String
    let question: String
    let endDate: Date
    let outcomes: String
    let clobTokenIds: String
    let outcomePrices: String?
    let acceptingOrders: Bool?
    let closed: Bool

    var resultados: [ResultadoPolymarket] {
        let decoder = JSONDecoder()
        guard let nombres = try? decoder.decode([String].self, from: Data(outcomes.utf8)),
              let tokens = try? decoder.decode([String].self, from: Data(clobTokenIds.utf8)),
              nombres.count == 2, tokens.count == 2, Set(tokens).count == 2,
              Set(nombres) == ["Yes", "No"] else { return [] }
        return zip(nombres, tokens).map { ResultadoPolymarket(nombre: $0 == "Yes" ? "Sí" : "No", token: $1) }
    }

    var distanciaAlCentro: Double {
        guard let outcomePrices,
              let precios = try? JSONDecoder().decode([String].self, from: Data(outcomePrices.utf8)),
              let precio = precios.first.flatMap(Double.init) else { return 1 }
        return abs(0.5 - precio)
    }
}

struct ResultadoPolymarket: Identifiable, Sendable {
    let nombre: String
    let token: String
    var id: String { token }
}

struct LibroPolymarket: Decodable, Sendable {
    struct Nivel: Decodable, Sendable {
        let price: String
        let size: String

        var precio: Decimal { Decimal(string: price, locale: Locale(identifier: "en_US_POSIX")) ?? 0 }
        var cantidad: Decimal { Decimal(string: size, locale: Locale(identifier: "en_US_POSIX")) ?? 0 }
        var valido: Bool { precio > 0 && precio <= 1 && cantidad > 0 }
    }

    let asset_id: String
    let bids: [Nivel]
    let asks: [Nivel]

    func niveles(compra: Bool) -> [Nivel] {
        (compra ? asks : bids).filter(\.valido).sorted {
            compra ? $0.precio < $1.precio : $0.precio > $1.precio
        }
    }

    func total(cantidad: Decimal, compra: Bool) throws -> Decimal {
        guard cantidad > 0 else { throw ErrorProyecto.datos("La cantidad debe ser positiva.") }
        var pendiente = cantidad
        var total: Decimal = 0
        for nivel in niveles(compra: compra) {
            let tomadas = min(pendiente, nivel.cantidad)
            total += tomadas * nivel.precio
            pendiente -= tomadas
            if pendiente == 0 { return total }
        }
        throw ErrorProyecto.datos("El libro no tiene liquidez para toda la cantidad.")
    }
}

enum PolymarketPublico {
    static func mercadosBTC() async throws -> [MercadoPolymarket] {
        struct Respuesta: Decodable {
            struct Evento: Decodable {
                let slug: String
                let markets: [MercadoPolymarket]
            }
            let events: [Evento]?
        }
        let respuesta: Respuesta = try await consultar("gamma-api.polymarket.com", ruta: "/public-search", [
            URLQueryItem(name: "q", value: "Bitcoin"),
            URLQueryItem(name: "events_status", value: "active"),
            URLQueryItem(name: "limit_per_type", value: "20"),
        ])
        return (respuesta.events ?? []).filter { $0.slug.hasPrefix("bitcoin-above-on-") }
            .flatMap(\.markets).filter { !$0.closed && $0.acceptingOrders == true && $0.endDate > .now && !$0.resultados.isEmpty }
            .sorted {
                $0.endDate == $1.endDate ? $0.distanciaAlCentro < $1.distanciaAlCentro : $0.endDate < $1.endDate
            }
    }

    static func libro(_ token: String) async throws -> LibroPolymarket {
        let libro: LibroPolymarket = try await consultar("clob.polymarket.com", ruta: "/book", [
            URLQueryItem(name: "token_id", value: token),
        ])
        guard libro.asset_id == token else { throw ErrorProyecto.datos("Polymarket devolvió un libro de otro resultado.") }
        return libro
    }

    static func consultar<T: Decodable>(_ host: String, ruta: String, _ parametros: [URLQueryItem]) async throws -> T {
        var enlace = URLComponents()
        enlace.scheme = "https"
        enlace.host = host
        enlace.path = ruta
        enlace.queryItems = parametros
        guard let url = enlace.url else { throw ErrorProyecto.datos("No se pudo construir la consulta de Polymarket.") }
        let solicitud = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        let (datos, respuesta) = try await URLSession.shared.data(for: solicitud)
        guard let http = respuesta as? HTTPURLResponse, http.statusCode == 200 else {
            throw ErrorProyecto.datos("Polymarket no devolvió los datos del mercado.")
        }
        let lector = JSONDecoder()
        lector.dateDecodingStrategy = .iso8601
        return try lector.decode(T.self, from: datos)
    }
}

struct CarteraPolymarket: Codable {
    struct Posicion: Codable, Identifiable {
        let id: String
        let mercado: String
        let resultado: String
        var cantidad: Decimal
        var costo: Decimal
    }

    struct Movimiento: Codable, Identifiable {
        let id: UUID
        let fecha: Date
        let mercado: String
        let resultado: String
        let compra: Bool
        let cantidad: Decimal
        let total: Decimal
        let resultadoRealizado: Decimal?
        let origen: String?
    }

    var saldo: Decimal = 10_000
    var posiciones: [Posicion] = []
    var historial: [Movimiento] = []

    mutating func ejecutar(mercado: MercadoPolymarket, resultado: ResultadoPolymarket,
                           libro: LibroPolymarket, cantidad: Decimal, compra: Bool, origen: String? = nil) throws {
        guard mercado.acceptingOrders == true, !mercado.closed, mercado.endDate > .now,
              mercado.resultados.contains(where: { $0.token == resultado.token }),
              libro.asset_id == resultado.token else {
            throw ErrorProyecto.datos("El contrato o el libro ya no es válido.")
        }
        let total = try libro.total(cantidad: cantidad, compra: compra)
        let indice = posiciones.firstIndex { $0.id == resultado.token }
        var pnl: Decimal?
        if compra {
            guard total <= saldo else { throw ErrorProyecto.datos("Saldo PAPER insuficiente.") }
            saldo -= total
            if let indice {
                posiciones[indice].cantidad += cantidad
                posiciones[indice].costo += total
            } else {
                posiciones.append(.init(id: resultado.token, mercado: mercado.question, resultado: resultado.nombre,
                                        cantidad: cantidad, costo: total))
            }
        } else {
            guard let indice, posiciones[indice].cantidad >= cantidad else {
                throw ErrorProyecto.datos("No tienes suficientes participaciones PAPER para vender.")
            }
            let posicion = posiciones[indice]
            let costo = posicion.cantidad == cantidad ? posicion.costo : posicion.costo * cantidad / posicion.cantidad
            pnl = total - costo
            saldo += total
            if posicion.cantidad == cantidad {
                posiciones.remove(at: indice)
            } else {
                posiciones[indice].cantidad -= cantidad
                posiciones[indice].costo -= costo
            }
        }
        historial.insert(.init(id: UUID(), fecha: .now, mercado: mercado.question, resultado: resultado.nombre,
                               compra: compra, cantidad: cantidad, total: total, resultadoRealizado: pnl, origen: origen), at: 0)
    }
}
