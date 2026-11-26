import SwiftUI

struct HistorialSpot: View {
    let cuenta: CuentaMEXC
    let parInicial: String?
    let recargaOrden: Int

    @State private var seleccion: String?
    @State private var simbolo = ""
    @State private var recarga = 0
    @State private var resultado: [CuentaMEXC.OrdenHistorial]?
    @State private var error: String?
    @State private var consultando = false

    private var par: String { seleccion ?? parInicial ?? "BTCUSDT" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Par", selection: Binding(get: { par }, set: { seleccion = $0 })) {
                    ForEach(Set(Mercado.pares + [par]).sorted(), id: \.self) { par in Text(par).tag(par) }
                }
                Spacer()
                Button("Actualizar órdenes", systemImage: "arrow.clockwise") { recarga += 1 }
                    .disabled(consultando)
            }
            HStack {
                TextField("Otro par (por ejemplo ETHBTC)", text: $simbolo).onSubmit(consultarSimbolo)
                Button("Buscar órdenes por par", action: consultarSimbolo)
            }
            Text("Últimos siete días · \(par)").font(.caption).foregroundStyle(.secondary)
            if consultando {
                ProgressView("Consultando MEXC…")
            } else if let error {
                Text(error).foregroundStyle(.orange)
            } else if let resultado {
                if resultado.isEmpty {
                    Text("MEXC no devolvió órdenes para este par.").foregroundStyle(.secondary)
                } else {
                    listado(resultado)
                }
            }
        }
        .task(id: "\(cuenta.identificador)-\(par)-\(recarga)-\(recargaOrden)") {
            await consultar(par)
        }
    }

    private func consultarSimbolo() {
        let nuevo = simbolo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !nuevo.isEmpty else { return }
        seleccion = nuevo
    }

    private func listado(_ ordenes: [CuentaMEXC.OrdenHistorial]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(ordenes) { orden in
                VStack(alignment: .leading, spacing: 3) {
                    LabeledContent(orden.side == "BUY" ? "Compra · \(orden.symbol)" : "Venta · \(orden.symbol)",
                                   value: estado(orden.status))
                    Text(orden.fecha.formatted(date: .abbreviated, time: .shortened) + " · Ejecutado: " + orden.executedQty)
                        .foregroundStyle(.secondary)
                    Text("ID MEXC: " + orden.id).foregroundStyle(.secondary).textSelection(.enabled)
                }.font(.caption)
                Divider()
            }
        }
    }

    @MainActor private func consultar(_ simbolo: String) async {
        consultando = true
        resultado = nil
        error = nil
        do {
            let ordenes = try await cuenta.historial(par: simbolo)
            guard !Task.isCancelled else { return }
            resultado = ordenes
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "No se pudo consultar el historial. \(error.localizedDescription)"
        }
        consultando = false
    }

    private func estado(_ codigo: String) -> String {
        switch codigo {
        case "FILLED": "Ejecutada"
        case "NEW": "Abierta"
        case "PARTIALLY_FILLED": "Ejecutada parcialmente"
        case "CANCELED", "PARTIALLY_CANCELED": "Cancelada"
        case "REJECTED": "Rechazada"
        case "EXPIRED": "Vencida"
        default: codigo
        }
    }
}
