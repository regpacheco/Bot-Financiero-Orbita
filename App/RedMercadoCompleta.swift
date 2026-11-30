import SwiftUI

struct RedMercadoCompleta: View {
    struct Fila: Identifiable {
        let par: String
        let precio: Double?
        let diaria: RedNeuronal.Lectura?
        let rapida: RedNeuronal.Lectura?
        let pronostico: Double?
        let decision: DecisionMercadoPaper?
        var accion: DecisionMercadoPaper.Accion? { decision?.accion }
        var id: String { par }
    }

    let filas: [Fila]
    let fuente: String
    let fecha: Date?
    let aprendizaje: AnyView
    private let lavanda = Color(red: 0.77, green: 0.68, blue: 1)
    private let menta = Color(red: 0.40, green: 0.98, blue: 0.72)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            panelMercado
            RedNeuronalMercado(pares: filas.map(\.par))
            PanelModeloAcademico()
            if ProcessInfo.processInfo.environment["ORBITA_ACADEMIC_PAPER"] == "1" {
                PanelPuentePaper()
            }
            HStack(spacing: 8) {
                metrica("Velas y rasgos", filas.filter { $0.diaria != nil }.count, lavanda)
                metrica("Pronósticos", filas.filter { $0.pronostico != nil }.count, lavanda)
                metrica("Comprar / vender", filas.filter { $0.accion == .comprar || $0.accion == .vender }.count, menta)
                metrica("Mantener", filas.filter { $0.accion == .mantener }.count, .orange)
            }
            aprendizaje
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Par")
                    Text("MEXC · USDT")
                    Text("Red diaria")
                    Text("Por cotización")
                    Text("Próx. cotización")
                    Text("Señal diaria")
                    Text("PAPER")
                }.fontWeight(.semibold).foregroundStyle(.secondary)
                ForEach(filas) { fila in
                    GridRow {
                        Text(fila.par).fontWeight(.semibold)
                        Text(fila.precio.map { $0.formatted(.number.precision(.significantDigits(1...9))) } ?? "—")
                        barras(fila.diaria?.activaciones ?? [], nombre: "Red diaria de " + fila.par)
                        barras(fila.rapida?.activaciones ?? [], nombre: "Red por cotización de " + fila.par)
                        Text(fila.rapida.map { numero($0.pronostico * RedNeuronal.escalaObjetivo) + " pb" } ?? "—")
                        Text(fila.pronostico.map { $0.formatted(.percent.precision(.fractionLength(3))) } ?? "—")
                        Text(fila.accion?.rawValue ?? "—")
                            .foregroundStyle(fila.accion == .comprar ? .green : fila.accion == .vender ? menta : .secondary)
                    }
                    if let decision = fila.decision {
                        Text(decision.motivo).foregroundStyle(.secondary).gridCellColumns(7)
                    }
                    Divider()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.caption, design: .monospaced))
        .padding(18)
        .background(Color(red: 0.023, green: 0.032, blue: 0.052), in: RoundedRectangle(cornerRadius: 14))
    }

    private var panelMercado: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Red de mercado").font(.largeTitle.bold())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text(fuente)
                    Text(fecha.map { $0.formatted(date: .omitted, time: .standard) } ?? "Esperando cotizaciones MEXC")
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                metrica("Pares", filas.count, lavanda)
                metrica("Cotizando", filas.filter { $0.precio != nil }.count, menta)
                metrica("Señales", filas.filter { $0.pronostico != nil }.count, lavanda)
                metrica("Decisiones", filas.filter { $0.decision != nil }.count, menta)
            }
            Text("Las barras muestran la actividad neuronal por par.")
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(red: 0.035, green: 0.046, blue: 0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func metrica(_ titulo: String, _ valor: Int, _ tono: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo).foregroundStyle(.secondary)
            Text(valor.formatted()).font(.title2.monospacedDigit().weight(.semibold)).foregroundStyle(tono)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tono.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
    }

    private func numero(_ valor: Double) -> String {
        valor.formatted(.number.precision(.fractionLength(4)))
    }

    @ViewBuilder private func barras(_ valores: [Double], nombre: String) -> some View {
        if valores.isEmpty {
            Text("Sin muestra").foregroundStyle(.secondary)
        } else {
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(valores.indices, id: \.self) { indice in
                    let valor = valores[indice]
                    let nivel = min(abs(valor), 2) / 2
                    RoundedRectangle(cornerRadius: 1)
                        .fill((valor >= 0 ? lavanda : menta).opacity(0.26 + nivel * 0.74))
                        .frame(height: 3 + nivel * 13)
                }
            }.frame(minWidth: 72, idealWidth: 110, maxWidth: 160, minHeight: 16)
                .accessibilityLabel(nombre + ", \(valores.count) activaciones")
        }
    }
}
