import Foundation

extension CuentaMEXC {
    enum TipoMovimiento: String, CaseIterable, Identifiable {
        case operaciones = "Compras y ventas"
        case depositos = "Depósitos"
        case retiros = "Retiros"
        case transferencias = "Transferencias"

        var id: Self { self }

        var alcance: String {
            switch self {
            case .operaciones: "Último mes para el par indicado"
            case .depositos, .retiros: "Últimos 90 días"
            case .transferencias: "Últimos seis meses · Spot ↔ Futuros y Fiat"
            }
        }
    }

    struct Movimiento: Identifiable {
        let id: String
        let tiempo: Int64
        let titulo: String
        let importe: String
        let detalle: String

        var fecha: Date { Date(timeIntervalSince1970: Double(tiempo) / 1_000) }
    }

    private struct Operacion: Decodable {
        let id: String
        let symbol: String
        let price: String
        let qty: String
        let quoteQty: String
        let commission: String
        let commissionAsset: String
        let time: Int64
        let isBuyer: Bool

        var movimiento: Movimiento {
            Movimiento(id: id, tiempo: time, titulo: (isBuyer ? "Compra · " : "Venta · ") + symbol,
                       importe: qty, detalle: "Precio: \(price) · Total: \(quoteQty) · Comisión: \(commission) \(commissionAsset)")
        }
    }

    private struct MovimientoWallet: Decodable {
        let id: String?
        let txId: String?
        let coin: String
        let amount: String
        let status: Int
        let insertTime: Int64?
        let applyTime: Int64?
        let network: String?
        let transactionFee: String?

        func movimiento(_ tipo: TipoMovimiento) throws -> Movimiento {
            guard let tiempo = insertTime ?? applyTime else {
                throw ErrorProyecto.datos("MEXC devolvió un movimiento sin fecha.")
            }
            let identificador = id ?? [txId ?? "", coin, amount, String(tiempo)].joined(separator: ":")
            var detalle = ["Estado MEXC: \(status)"]
            if let network { detalle.append("Red: \(network)") }
            if let transactionFee { detalle.append("Comisión: \(transactionFee) \(coin)") }
            return Movimiento(id: identificador, tiempo: tiempo, titulo: tipo == .depositos ? "Depósito" : "Retiro",
                              importe: "\(amount) \(coin)", detalle: detalle.joined(separator: " · "))
        }
    }

    private struct Transferencia: Decodable {
        let tranId: String
        let asset: String
        let amount: String
        let fromAccountType: String
        let toAccountType: String
        let status: String
        let timestamp: Int64

        var movimiento: Movimiento {
            Movimiento(id: tranId, tiempo: timestamp, titulo: "\(fromAccountType) → \(toAccountType)",
                       importe: "\(amount) \(asset)", detalle: status)
        }
    }

    private struct PaginaTransferencias: Decodable {
        let rows: [Transferencia]
        let total: Int
    }

    static func validarSimboloHistorial(_ par: String) throws {
        guard par.range(of: #"^[A-Z0-9]{3,40}$"#, options: .regularExpression) != nil else {
            throw ErrorProyecto.datos("Escribe el símbolo completo, por ejemplo BTCUSDT.")
        }
    }

    func movimientos(_ tipo: TipoMovimiento, par: String) async throws -> [Movimiento] {
        let ahora = Date.now
        let calendario = Calendar(identifier: .gregorian)
        let fin = Int64(ahora.timeIntervalSince1970 * 1_000)
        let resultado: [Movimiento]
        switch tipo {
        case .operaciones:
            try Self.validarSimboloHistorial(par)
            let inicio = calendario.date(byAdding: .month, value: -1, to: ahora) ?? ahora
            resultado = try await consultarVentanas(desde: Int64(inicio.timeIntervalSince1970 * 1_000) + 60_000, hasta: fin) { rango in
                let datos = try await solicitar("myTrades", parametros: rango + [("symbol", par)])
                return try JSONDecoder().decode([Operacion].self, from: datos).map(\.movimiento)
            }
        case .depositos, .retiros:
            let ruta = tipo == .depositos ? "capital/deposit/hisrec" : "capital/withdraw/history"
            resultado = try await consultarVentanas(desde: fin - 90 * Modelo.dia + 60_000, hasta: fin) { rango in
                let datos = try await solicitar(ruta, parametros: rango)
                return try JSONDecoder().decode([MovimientoWallet].self, from: datos).map { try $0.movimiento(tipo) }
            }
        case .transferencias:
            let inicio = calendario.date(byAdding: .month, value: -6, to: ahora) ?? ahora
            resultado = try await transferencias(desde: Int64(inicio.timeIntervalSince1970 * 1_000) + 60_000, hasta: fin)
        }
        var vistos = Set<String>()
        return resultado.filter { vistos.insert($0.id).inserted }.sorted {
            $0.tiempo == $1.tiempo ? $0.id < $1.id : $0.tiempo > $1.tiempo
        }
    }

    private func consultarVentanas(desde: Int64, hasta: Int64,
                                   consultar: ([(String, String)]) async throws -> [Movimiento]) async throws -> [Movimiento] {
        var final = hasta
        var resultado: [Movimiento] = []
        while final >= desde {
            let inicial = max(desde, final - 7 * Modelo.dia + 1)
            resultado += try await consultarTramo(desde: inicial, hasta: final, consultar: consultar)
            final = inicial - 1
        }
        return resultado
    }

    private func consultarTramo(desde: Int64, hasta: Int64,
                                consultar: ([(String, String)]) async throws -> [Movimiento]) async throws -> [Movimiento] {
        try Task.checkCancellation()
        let registros = try await consultar([("startTime", String(desde)), ("endTime", String(hasta)), ("limit", "1000")])
        guard registros.count >= 1000 else { return registros }
        guard desde < hasta else {
            throw ErrorProyecto.datos("MEXC alcanzó el límite de registros en un mismo instante.")
        }
        let mitad = desde + (hasta - desde) / 2
        let anteriores = try await consultarTramo(desde: desde, hasta: mitad, consultar: consultar)
        let posteriores = try await consultarTramo(desde: mitad + 1, hasta: hasta, consultar: consultar)
        return anteriores + posteriores
    }

    private func transferencias(desde: Int64, hasta: Int64) async throws -> [Movimiento] {
        var resultado: [Movimiento] = []
        for (origen, destino) in [("SPOT", "FUTURES"), ("FUTURES", "SPOT"), ("SPOT", "OTC"), ("OTC", "SPOT")] {
            var pagina = 1
            while true {
                try Task.checkCancellation()
                let datos = try await solicitar("capital/transfer", parametros: [
                    ("fromAccountType", origen), ("toAccountType", destino),
                    ("startTime", String(desde)), ("endTime", String(hasta)),
                    ("page", String(pagina)), ("size", "100")
                ])
                let decodificador = JSONDecoder()
                let respuesta: PaginaTransferencias
                if let paginas = try? decodificador.decode([PaginaTransferencias].self, from: datos) {
                    guard let primera = paginas.first else { break }
                    respuesta = primera
                } else {
                    respuesta = try decodificador.decode(PaginaTransferencias.self, from: datos)
                }
                resultado += respuesta.rows.map(\.movimiento)
                if respuesta.rows.isEmpty || pagina * 100 >= respuesta.total { break }
                pagina += 1
            }
        }
        return resultado
    }
}
