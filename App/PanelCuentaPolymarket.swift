import SwiftUI

enum CuentaPolymarketPublica {
    struct Posicion: Decodable, Identifiable {
        let token_id: String
        let title: String
        let outcome: String
        let current_size: Decimal
        let current_value: Decimal
        var id: String { token_id }
    }

    struct Movimiento: Decodable {
        let timestamp: Int64
        let type: String
        let side: String?
        let title: String?
        let outcome: String?
        let usdc_size: Decimal?
        var fecha: Date { Date(timeIntervalSince1970: Double(timestamp)) }
    }

    struct Pagina<Fila: Decodable>: Decodable {
        struct Paginacion: Decodable {
            let next_cursor: String?
        }
        let data: [Fila]
        let pagination: Paginacion
    }

    static func normalizar(_ cadena: String) -> String? {
        let direccion = cadena.trimmingCharacters(in: .whitespacesAndNewlines)
        guard direccion.range(of: #"^0x[0-9a-fA-F]{40}$"#, options: .regularExpression) != nil else { return nil }
        return direccion.lowercased()
    }

    static func valor(_ direccion: String) async throws -> Decimal {
        struct Respuesta: Decodable {
            struct Datos: Decodable { let value: Decimal }
            let data: Datos
        }
        let respuesta: Respuesta = try await consultar("value", direccion: direccion)
        return respuesta.data.value
    }

    static func posiciones(_ direccion: String, cursor: String? = nil) async throws -> Pagina<Posicion> {
        try await consultar("positions", direccion: direccion, cursor: cursor, parametros: [
            URLQueryItem(name: "filter_amount", value: "0"),
        ])
    }

    static func movimientos(_ direccion: String, cursor: String? = nil) async throws -> Pagina<Movimiento> {
        try await consultar("activity", direccion: direccion, cursor: cursor, parametros: [
            URLQueryItem(name: "exclude_deposits_withdrawals", value: "false"),
        ])
    }

    private static func consultar<T: Decodable>(_ ruta: String, direccion: String, cursor: String? = nil,
                                                parametros: [URLQueryItem] = []) async throws -> T {
        guard normalizar(direccion) != nil else { throw ErrorProyecto.datos("La dirección de Polymarket no es válida.") }
        var consulta = [URLQueryItem(name: "user", value: direccion)] + parametros
        if let cursor {
            consulta.append(URLQueryItem(name: "cursor", value: cursor))
        } else if ruta != "value" {
            consulta.append(URLQueryItem(name: "limit", value: "25"))
        }
        return try await PolymarketPublico.consultar("data-api.polymarket.com", ruta: "/v2/" + ruta, consulta)
    }
}

struct PanelCuentaPolymarket: View {
    @AppStorage("orbita.polymarket.direccionPublica") private var direccion = ""
    @State private var texto = ""
    @State private var valor: Decimal?
    @State private var posiciones: [CuentaPolymarketPublica.Posicion] = []
    @State private var movimientos: [CuentaPolymarketPublica.Movimiento] = []
    @State private var cursorPosiciones: String?
    @State private var cursorMovimientos: String?
    @State private var consultando = false
    @State private var actualizado: Date?
    @State private var error: String?
    @State private var recarga = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Consulta de solo lectura con la dirección pública de tu perfil de Polymarket.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("Dirección pública 0x…", text: $texto).onSubmit(conectar)
                Button("Consultar cuenta", action: conectar).disabled(consultando)
                Link("Abrir Polymarket", destination: URL(string: "https://polymarket.com/")!)
            }
            if !direccion.isEmpty {
                HStack {
                    Text(direccion).font(.caption.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Actualizar", systemImage: "arrow.clockwise") { recarga += 1 }.disabled(consultando)
                }
            }
            if consultando { ProgressView("Consultando Polymarket…") }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            if let valor, let actualizado {
                LabeledContent("Valor de las posiciones", value: importe(valor))
                Text("Consultado a las \(actualizado.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("Posiciones").font(.headline)
                if posiciones.isEmpty { Text("Polymarket no devolvió posiciones abiertas.").foregroundStyle(.secondary) }
                ForEach(posiciones) { item in
                    LabeledContent("\(item.title) · \(item.outcome)",
                                   value: "\(formato(item.current_size)) participaciones · \(importe(item.current_value))")
                }
                if let cursorPosiciones {
                    Button("Ver más posiciones") { Task { await ampliarPosiciones(cursorPosiciones) } }.disabled(consultando)
                }
                Divider()
                Text("Actividad").font(.headline)
                if movimientos.isEmpty { Text("Polymarket no devolvió actividad para esta dirección.").foregroundStyle(.secondary) }
                ForEach(movimientos.indices, id: \.self) { indice in
                    let item = movimientos[indice]
                    VStack(alignment: .leading, spacing: 3) {
                        LabeledContent(descripcion(item), value: item.usdc_size.map(importe) ?? "—")
                        Text(item.fecha.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let cursorMovimientos {
                    Button("Ver más actividad") { Task { await ampliarMovimientos(cursorMovimientos) } }.disabled(consultando)
                }
            }
        }
        .onAppear { if texto.isEmpty { texto = direccion } }
        .task(id: "\(direccion):\(recarga)") { await consultar(direccion) }
    }

    private func conectar() {
        guard let nueva = CuentaPolymarketPublica.normalizar(texto) else {
            error = "Introduce la dirección pública de tu perfil: 0x seguido de 40 caracteres hexadecimales."
            return
        }
        if nueva == direccion {
            recarga += 1
        } else {
            direccion = nueva
        }
    }

    private func consultar(_ cuenta: String) async {
        guard !cuenta.isEmpty else { return }
        consultando = true
        error = nil
        valor = nil
        posiciones = []
        movimientos = []
        cursorPosiciones = nil
        cursorMovimientos = nil
        defer { if !Task.isCancelled && direccion == cuenta { consultando = false } }
        do {
            async let total = CuentaPolymarketPublica.valor(cuenta)
            async let cartera = CuentaPolymarketPublica.posiciones(cuenta)
            async let actividad = CuentaPolymarketPublica.movimientos(cuenta)
            let (nuevoValor, nuevasPosiciones, nuevosMovimientos) = try await (total, cartera, actividad)
            guard !Task.isCancelled, direccion == cuenta else { return }
            valor = nuevoValor
            posiciones = nuevasPosiciones.data
            movimientos = nuevosMovimientos.data
            cursorPosiciones = nuevasPosiciones.pagination.next_cursor
            cursorMovimientos = nuevosMovimientos.pagination.next_cursor
            actualizado = .now
        } catch {
            guard !Task.isCancelled, direccion == cuenta else { return }
            self.error = "No se pudo consultar la cuenta. \(error.localizedDescription)"
        }
    }

    private func ampliarPosiciones(_ cursor: String) async {
        guard !consultando else { return }
        let cuenta = direccion
        consultando = true
        error = nil
        defer { if direccion == cuenta { consultando = false } }
        do {
            let pagina = try await CuentaPolymarketPublica.posiciones(cuenta, cursor: cursor)
            guard direccion == cuenta else { return }
            var vistos = Set(posiciones.map(\.id))
            posiciones.append(contentsOf: pagina.data.filter { vistos.insert($0.id).inserted })
            cursorPosiciones = pagina.pagination.next_cursor
        } catch {
            if direccion == cuenta { self.error = "No se pudo cargar la siguiente página de posiciones." }
        }
    }

    private func ampliarMovimientos(_ cursor: String) async {
        guard !consultando else { return }
        let cuenta = direccion
        consultando = true
        error = nil
        defer { if direccion == cuenta { consultando = false } }
        do {
            let pagina = try await CuentaPolymarketPublica.movimientos(cuenta, cursor: cursor)
            guard direccion == cuenta else { return }
            movimientos.append(contentsOf: pagina.data)
            cursorMovimientos = pagina.pagination.next_cursor
        } catch {
            if direccion == cuenta { self.error = "No se pudo cargar la siguiente página de actividad." }
        }
    }

    private func descripcion(_ item: CuentaPolymarketPublica.Movimiento) -> String {
        let tipo: String
        switch (item.type, item.side) {
        case ("TRADE", "BUY"): tipo = "Compra"
        case ("TRADE", "SELL"): tipo = "Venta"
        case ("DEPOSIT", _): tipo = "Depósito"
        case ("WITHDRAWAL", _): tipo = "Retiro"
        case ("REDEEM", _): tipo = "Liquidación"
        default: tipo = item.type
        }
        return ([tipo] + [item.title, item.outcome].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
    }

    private func formato(_ numero: Decimal) -> String {
        numero.formatted(.number.precision(.fractionLength(0...6)))
    }

    private func importe(_ numero: Decimal) -> String {
        numero.formatted(.number.precision(.fractionLength(2...4))) + " USD"
    }
}
