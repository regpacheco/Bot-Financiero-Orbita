import SwiftUI

struct MovimientosSpot: View {
    let cuenta: CuentaMEXC
    let parInicial: String?
    let recargaOrden: Int

    @State private var tipo: CuentaMEXC.TipoMovimiento = .operaciones
    @State private var simbolo = ""
    @State private var parConsultado: String?
    @State private var recarga = 0
    @State private var movimientos: [CuentaMEXC.Movimiento] = []
    @State private var error: String?
    @State private var consultando = true
    @State private var limiteVisible = 40

    private var par: String { parConsultado ?? parInicial ?? "BTCUSDT" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Movimientos", selection: $tipo) {
                ForEach(CuentaMEXC.TipoMovimiento.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if tipo == .operaciones {
                HStack {
                    TextField("Par (por ejemplo BTCUSDT)", text: $simbolo)
                        .onSubmit(consultarSimbolo)
                    Button("Buscar par", action: consultarSimbolo)
                }
            }
            HStack {
                Text(tipo == .operaciones ? "\(tipo.alcance) · \(par)" : tipo.alcance)
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Actualizar movimientos", systemImage: "arrow.clockwise") { recarga += 1 }
                    .disabled(consultando)
            }
            if consultando {
                ProgressView("Consultando MEXC…")
            } else if let error {
                Text(error).foregroundStyle(.orange)
                if tipo == .depositos || tipo == .retiros {
                    Text("Permiso de lectura requerido en MEXC: View Deposit/Withdrawal Details.")
                        .font(.caption)
                } else if tipo == .transferencias {
                    Text("Permiso de lectura requerido en MEXC: Read transfer information.")
                        .font(.caption)
                }
            } else if movimientos.isEmpty {
                Text("MEXC no devolvió movimientos para esta consulta.").foregroundStyle(.secondary)
            } else {
                ForEach(movimientos.prefix(limiteVisible)) { movimiento in
                    LabeledContent(movimiento.titulo, value: movimiento.importe)
                    Text(movimiento.fecha.formatted(date: .abbreviated, time: .shortened) + " · " + movimiento.detalle)
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                }
                if movimientos.count > limiteVisible {
                    Button("Ver más movimientos") { limiteVisible += 40 }
                }
            }
            Link("Consultar estado de cuenta completo en MEXC",
                 destination: URL(string: "https://www.mexc.com/support/article/how-to-use-the-spot-statement-441167547314136064")!)
                .font(.caption)
        }
        .task(id: "\(tipo.rawValue)/\(par)/\(recarga)/\(recargaOrden)") {
            await consultar()
        }
    }

    private func consultarSimbolo() {
        let nuevo = simbolo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !nuevo.isEmpty else { return }
        parConsultado = nuevo
    }

    @MainActor private func consultar() async {
        consultando = true
        movimientos = []
        error = nil
        limiteVisible = 40
        do {
            let resultado = try await cuenta.movimientos(tipo, par: par)
            guard !Task.isCancelled else { return }
            movimientos = resultado
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "No se pudieron consultar \(tipo.rawValue.lowercased()). \(error.localizedDescription)"
        }
        consultando = false
    }
}
