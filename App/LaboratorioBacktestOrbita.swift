import Charts
import SwiftUI

struct LaboratorioBacktestOrbita: View {
    let resultado: Evaluacion
    let fuente: String
    let abrirOperacion: (Operacion) -> Void
    @State private var filtro: Filtro = .todas
    @State private var consulta = ""
    @State private var fechaExplorada: Date?
    @State private var diaFiltrado: Date?

    private let menta = Color(red: 0.46, green: 0.94, blue: 0.77)
    private let lavanda = Color(red: 0.72, green: 0.66, blue: 1)

    private enum Filtro: String, CaseIterable {
        case todas = "Todas", rentables = "Ganancias", perdidas = "Pérdidas"
        func incluye(_ neto: Double) -> Bool {
            switch self {
            case .todas: true
            case .rentables: neto > 0
            case .perdidas: neto < 0
            }
        }
    }

    private struct Punto: Identifiable {
        let fecha: Date
        let patrimonio: Double
        let caida: Double
        var id: Date { fecha }
    }

    private var puntos: [Punto] {
        var maximo = Modelo.capitalInicial
        return resultado.curva.map { punto in
            maximo = max(maximo, punto.saldo)
            return Punto(fecha: punto.fecha, patrimonio: punto.saldo, caida: punto.saldo / maximo - 1)
        }
    }

    var body: some View {
        let serie = puntos
        let elegida = (fechaExplorada ?? diaFiltrado?.addingTimeInterval(86_400)).flatMap { fecha in
            serie.min { abs($0.fecha.timeIntervalSince(fecha)) < abs($1.fecha.timeIntervalSince(fecha)) }
        }
        let operaciones = resultado.historial
        let ganancias = operaciones.count { $0.neto > 0 }
        let mostradas = operaciones.filter {
            let dia = Modelo.inicioDiaUTC(Date(timeIntervalSince1970: Double($0.fecha) / 1_000))
            return (diaFiltrado == nil || diaFiltrado == dia)
                && filtro.incluye($0.neto)
                && (consulta.isEmpty || $0.par.localizedCaseInsensitiveContains(consulta))
        }.sorted { $0.fecha > $1.fecha }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Backtest intradía", systemImage: "chart.xyaxis.line")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Spacer()
                Text(fuente).font(.caption.monospaced()).foregroundStyle(menta)
            }
            HStack(spacing: 8) {
                metrica("Capital final", importePaper(resultado.capitalFinal), color: menta)
                metrica("Retorno neto", porcentaje(resultado.capitalFinal / Modelo.capitalInicial - 1), color: lavanda)
                metrica("Caída máxima", porcentaje(serie.map(\.caida).min() ?? 0), color: .orange)
                metrica("Operaciones rentables", "\(ganancias) / \(operaciones.count)", color: menta)
            }
            if !serie.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Patrimonio simulado").font(.headline)
                        Spacer()
                        if let elegida {
                            Text(fechaUTC(elegida.fecha) + " · " + importePaper(elegida.patrimonio))
                                .font(.caption.monospaced()).foregroundStyle(menta)
                        }
                    }
                    Chart {
                        RuleMark(y: .value("Capital inicial", Modelo.capitalInicial))
                            .foregroundStyle(Color.secondary.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 5]))
                        ForEach(serie) { punto in
                            LineMark(x: .value("Fecha", punto.fecha), y: .value("USDT", punto.patrimonio))
                                .interpolationMethod(.stepEnd)
                                .foregroundStyle(menta)
                        }
                        if let elegida {
                            RuleMark(x: .value("Fecha elegida", elegida.fecha)).foregroundStyle(lavanda.opacity(0.6))
                            PointMark(x: .value("Fecha", elegida.fecha), y: .value("USDT", elegida.patrimonio))
                                .foregroundStyle(lavanda)
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXSelection(value: $fechaExplorada)
                    .frame(height: 195)
                    HStack {
                        Text("Línea punteada: capital inicial").foregroundStyle(.secondary)
                        Spacer()
                        Picker("Jornada UTC", selection: $diaFiltrado) {
                            Text("Todas las jornadas").tag(nil as Date?)
                            ForEach(serie.dropFirst().reversed()) { punto in
                                // Cada cierre se registra a las 00:00 UTC del día siguiente.
                                let dia = Modelo.inicioDiaUTC(punto.fecha.addingTimeInterval(-1))
                                Text(fechaUTC(dia)).tag(Optional(dia))
                            }
                        }.frame(width: 250)
                    }.font(.caption)
                    Text("Caída desde el máximo").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Chart(serie) { punto in
                        AreaMark(x: .value("Fecha", punto.fecha), y: .value("Caída", punto.caida))
                            .foregroundStyle(lavanda.opacity(0.44))
                    }
                    .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.Percent()) }
                    .chartXAxis(.hidden)
                    .frame(height: 70)
                }
                .padding(14)
                .background { RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.36)) }
            }
            HStack {
                Text("Revisión de operaciones").font(.headline)
                Spacer()
                Text("\(mostradas.count) resultados").font(.caption.monospaced()).foregroundStyle(.secondary)
                if let diaFiltrado {
                    Button(fechaUTC(diaFiltrado), systemImage: "xmark.circle") { self.diaFiltrado = nil }
                        .help("Quitar filtro de fecha")
                }
            }
            HStack {
                TextField("Buscar par", text: $consulta).textFieldStyle(.roundedBorder)
                Picker("Resultado", selection: $filtro) {
                    ForEach(Filtro.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 260)
            }
            if mostradas.isEmpty {
                Text("No hay operaciones para este filtro.").foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 0) {
                ForEach(mostradas) { operacion in
                    Button { abrirOperacion(operacion) } label: {
                        HStack {
                            Text(operacion.par).fontWeight(.semibold).frame(width: 100, alignment: .leading)
                            Text(String(Date(timeIntervalSince1970: Double(operacion.fecha) / 1_000)
                                .ISO8601Format().prefix(10)) + " UTC").foregroundStyle(.secondary)
                            Spacer()
                            Text(porcentaje(operacion.neto))
                                .foregroundStyle(operacion.neto >= 0 ? menta : .orange)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.padding(.vertical, 7).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }.font(.caption.monospaced())
        }
        .padding(16)
        .background(Color(red: 0.04, green: 0.055, blue: 0.08), in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: fuente) {
            fechaExplorada = nil
            diaFiltrado = nil
        }
    }

    private func fechaUTC(_ fecha: Date) -> String {
        String(fecha.ISO8601Format().prefix(10)) + " UTC"
    }

    private func metrica(_ titulo: String, _ valor: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(titulo).font(.caption).foregroundStyle(.secondary)
            Text(valor).font(.system(.title3, design: .monospaced).weight(.semibold)).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }

    private func porcentaje(_ valor: Double) -> String {
        (valor > 0 ? "+" : "") + valor.formatted(.percent.precision(.fractionLength(2)))
    }
}
