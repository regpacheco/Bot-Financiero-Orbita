import SwiftUI

struct PanelPolymarketPaper: View {
    let pronostico: PronosticoPolymarketPaper?
    @Binding var botActivo: Bool
    @State private var estadoBot = "En pausa"
    @State private var ultimoIntento: Date?

    @AppStorage("orbita.polymarket.paper.v1") private var guardada = Data()
    @State private var mercados: [MercadoPolymarket] = []
    @State private var seleccionado: String?
    @State private var libros: [String: LibroPolymarket] = [:]
    @State private var cantidad = "5"
    @State private var aviso: String?
    @State private var errorLibro: String?
    @State private var operando = false

    private var mercado: MercadoPolymarket? { mercados.first { $0.id == seleccionado } }
    private var cartera: CarteraPolymarket? {
        guard !guardada.isEmpty else { return CarteraPolymarket() }
        return try? JSONDecoder().decode(CarteraPolymarket.self, from: guardada)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Polymarket PAPER").font(.headline)
            Toggle("Operar automáticamente en Polymarket PAPER", isOn: $botActivo)
                .toggleStyle(.switch)
            if botActivo {
                Text(estadoBot).font(.caption).foregroundStyle(.secondary)
                if let mercado, let probabilidad = probabilidad(mercado, ahora: .now) {
                    LabeledContent("Probabilidad estimada de Sí", value: probabilidad.formatted(.percent.precision(.fractionLength(1))))
                }
            }
            Text("Estimación experimental con el pronóstico diario de BTC. Llenados simulados con el libro público, sin comisiones ni liquidación al vencimiento.")
                .font(.caption).foregroundStyle(.secondary)
            if let cartera {
                LabeledContent("Saldo virtual Polymarket", value: formato(cartera.saldo) + " USD")
            }
            HStack {
                if !mercados.isEmpty {
                    Picker("Contrato de BTC", selection: $seleccionado) {
                        ForEach(mercados) { Text($0.question).tag(Optional($0.id)) }
                    }.disabled(operando)
                }
                Button("Actualizar contratos", systemImage: "arrow.clockwise") { Task { await cargarMercados() } }
                    .disabled(operando)
            }
            if let mercado {
                LabeledContent("Vencimiento", value: mercado.endDate.formatted(date: .abbreviated, time: .shortened))
                TextField("Participaciones", text: $cantidad).frame(maxWidth: 170)
                ForEach(mercado.resultados) { resultado in
                    let libro = libros[resultado.token]
                    HStack {
                        Text(resultado.nombre).fontWeight(.semibold)
                        Spacer()
                        Text("Compra: " + (libro?.niveles(compra: true).first.map { formato($0.precio) + " USD" } ?? "—"))
                        Text("Venta: " + (libro?.niveles(compra: false).first.map { formato($0.precio) + " USD" } ?? "—"))
                        Button("Comprar \(resultado.nombre)") { Task { await operar(mercado, resultado, compra: true) } }
                            .disabled(botActivo || operando || libro?.niveles(compra: true).isEmpty != false)
                        Button("Vender \(resultado.nombre)") { Task { await operar(mercado, resultado, compra: false) } }
                            .disabled(botActivo || operando || libro?.niveles(compra: false).isEmpty != false
                                      || cartera?.posiciones.contains(where: { $0.id == resultado.token }) != true)
                    }.font(.subheadline)
                }
            }
            if let errorLibro { Text(errorLibro).font(.caption).foregroundStyle(.orange) }
            if let aviso { Text(aviso).font(.caption).foregroundStyle(.secondary) }
            if let cartera {
                Divider()
                Text("Posiciones PAPER").font(.headline)
                if cartera.posiciones.isEmpty { Text("Sin posiciones abiertas.").foregroundStyle(.secondary) }
                ForEach(cartera.posiciones) { item in
                    LabeledContent("\(item.resultado) · \(item.mercado)", value: "\(formato(item.cantidad)) participaciones")
                }
                Text("Historial PAPER").font(.headline)
                if cartera.historial.isEmpty { Text("Sin operaciones todavía.").foregroundStyle(.secondary) }
                ForEach(cartera.historial.prefix(20)) { item in
                    LabeledContent("\(item.compra ? "Compra" : "Venta") \(item.resultado) · \(item.mercado)",
                                   value: formato(item.total) + " USD")
                    if item.origen == "bot" { Text("Bot Polymarket PAPER").font(.caption).foregroundStyle(.secondary) }
                    if let pnl = item.resultadoRealizado {
                        Text("Resultado realizado: \(formato(pnl)) USD").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { await cargarMercados() }
        .onChange(of: seleccionBot) { _, _ in evaluarBot() }
        .onChange(of: botActivo) { _, _ in evaluarBot() }
        .task(id: seleccionado) {
            libros = [:]
            errorLibro = nil
            guard let mercado else { return }
            while !Task.isCancelled {
                do {
                    var nuevos: [String: LibroPolymarket] = [:]
                    for resultado in mercado.resultados {
                        nuevos[resultado.token] = try await PolymarketPublico.libro(resultado.token)
                    }
                    guard !Task.isCancelled else { return }
                    libros = nuevos
                    errorLibro = nil
                    evaluarBot()
                } catch {
                    guard !Task.isCancelled else { return }
                    libros = [:]
                    errorLibro = "No se pudieron actualizar los libros de Polymarket."
                }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            }
        }
    }

    private var seleccionBot: String {
        let precios = libros.keys.sorted().map { token in
            let libro = libros[token]
            return "\(token):\(libro?.asks.first?.price ?? ""):\(libro?.bids.first?.price ?? "")"
        }.joined(separator: "|")
        return "\(seleccionado ?? ""):\(pronostico?.fechaSpot.timeIntervalSince1970 ?? 0):\(precios)"
    }

    private func probabilidad(_ mercado: MercadoPolymarket, ahora: Date) -> Double? {
        guard let umbral = EstrategiaPolymarketPaper.umbral(de: mercado.question) else { return nil }
        return pronostico?.probabilidad(umbral: umbral, vencimiento: mercado.endDate, ahora: ahora)
    }

    private func evaluarBot() {
        guard botActivo, !operando, let mercado, let cartera else { return }
        let ahora = Date.now
        let restante = mercado.endDate.timeIntervalSince(ahora)
        let probabilidadSi = probabilidad(mercado, ahora: ahora)
        if let posicion = cartera.posiciones.first {
            guard cartera.posiciones.count == 1,
                  let resultado = mercado.resultados.first(where: { $0.token == posicion.id }),
                  let libro = libros[resultado.token] else {
                estadoBot = "Selecciona el contrato de la posición abierta para que el bot pueda vigilarla."
                return
            }
            guard restante > 0 else {
                estadoBot = "El contrato venció. La liquidación automática está pendiente."
                return
            }
            let estimacion = probabilidadSi.map { resultado.nombre == "Sí" ? $0 : 1 - $0 }
            if EstrategiaPolymarketPaper.cerrar(probabilidad: estimacion, restante: restante,
                                                libro: libro, cantidad: posicion.cantidad) {
                ejecutarBot(mercado, resultado, compra: false, unidades: posicion.cantidad)
            } else {
                estadoBot = "Vigilando la posición PAPER de \(resultado.nombre)."
            }
            return
        }
        guard restante > 15 * 60, let probabilidadSi else {
            estadoBot = "Esperando un pronóstico BTC actualizado y un vencimiento dentro de su jornada."
            return
        }
        let candidatos = mercado.resultados.compactMap { resultado -> (ResultadoPolymarket, Double)? in
            guard let libro = libros[resultado.token],
                  let ventaja = EstrategiaPolymarketPaper.ventajaCompra(
                    probabilidad: resultado.nombre == "Sí" ? probabilidadSi : 1 - probabilidadSi, libro: libro
                  ) else { return nil }
            return (resultado, ventaja)
        }
        if let candidato = candidatos.max(by: { $0.1 < $1.1 }) {
            ejecutarBot(mercado, candidato.0, compra: true, unidades: EstrategiaPolymarketPaper.participaciones)
        } else {
            estadoBot = "Vigilando el libro. La estimación aún no supera el precio y el margen del bot."
        }
    }

    private func ejecutarBot(_ mercado: MercadoPolymarket, _ resultado: ResultadoPolymarket,
                             compra: Bool, unidades: Decimal) {
        let ahora = Date.now
        guard ultimoIntento.map({ ahora.timeIntervalSince($0) >= 30 }) ?? true else { return }
        ultimoIntento = ahora
        operando = true
        estadoBot = compra ? "Verificando compra PAPER…" : "Verificando venta PAPER…"
        Task {
            defer { operando = false }
            do {
                let libro = try await PolymarketPublico.libro(resultado.token)
                guard botActivo, seleccionado == mercado.id, var cartera else { return }
                let ahora = Date.now
                let restante = mercado.endDate.timeIntervalSince(ahora)
                let estimacion = probabilidad(mercado, ahora: ahora).map { resultado.nombre == "Sí" ? $0 : 1 - $0 }
                if compra {
                    guard cartera.posiciones.isEmpty, restante > 15 * 60, let estimacion,
                          EstrategiaPolymarketPaper.ventajaCompra(probabilidad: estimacion, libro: libro) != nil else {
                        estadoBot = "El libro cambió antes de la compra. El bot sigue observando."
                        return
                    }
                } else if !EstrategiaPolymarketPaper.cerrar(probabilidad: estimacion, restante: restante,
                                                          libro: libro, cantidad: unidades) {
                    estadoBot = "El libro cambió antes de la venta. El bot sigue observando."
                    return
                }
                try cartera.ejecutar(mercado: mercado, resultado: resultado, libro: libro, cantidad: unidades,
                                     compra: compra, origen: "bot")
                guardada = try JSONEncoder().encode(cartera)
                estadoBot = compra ? "Compra PAPER automática registrada." : "Venta PAPER automática registrada."
            } catch {
                estadoBot = error.localizedDescription
            }
        }
    }

    private func cargarMercados() async {
        do {
            let nuevos = try await PolymarketPublico.mercadosBTC()
            mercados = nuevos
            if !nuevos.contains(where: { $0.id == seleccionado }) { seleccionado = nuevos.first?.id }
            aviso = nuevos.isEmpty ? "Polymarket no devolvió contratos BTC abiertos." : nil
        } catch {
            guard !Task.isCancelled else { return }
            aviso = "No se pudieron consultar los contratos BTC: \(error.localizedDescription)"
        }
    }

    private func operar(_ mercado: MercadoPolymarket, _ resultado: ResultadoPolymarket, compra: Bool) async {
        guard !operando else { return }
        let texto = cantidad.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard texto.range(of: #"^[0-9]{1,7}(\.[0-9]{1,4})?$"#, options: .regularExpression) != nil,
              let unidades = Decimal(string: texto, locale: Locale(identifier: "en_US_POSIX")), unidades > 0 else {
            aviso = "Escribe una cantidad positiva de participaciones."
            return
        }
        operando = true
        defer { operando = false }
        do {
            let libro = try await PolymarketPublico.libro(resultado.token)
            guard var cartera else { throw ErrorProyecto.datos("No se pudo leer la cartera PAPER guardada.") }
            try cartera.ejecutar(mercado: mercado, resultado: resultado, libro: libro, cantidad: unidades, compra: compra)
            guardada = try JSONEncoder().encode(cartera)
            aviso = compra ? "Compra PAPER registrada." : "Venta PAPER registrada."
        } catch {
            aviso = error.localizedDescription
        }
    }

    private func formato(_ valor: Decimal) -> String {
        valor.formatted(.number.precision(.fractionLength(0...4)))
    }
}
