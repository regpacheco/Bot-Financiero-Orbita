import Charts
import SwiftUI

struct GraficaMercadoPaper: View {
    let par: String
    let velas: [Vela]
    let cartera: Cartera?
    let precioActual: Double?
    let fechaPrecio: Date?
    let fuente: String
    let color: Color
    @State private var dias = 30
    @State private var indicadores = Set(IndicadorGrafica.allCases)
    @State private var mostrarVelas = true
    @State private var fechaSeleccionada: Date?

    private struct Marca: Identifiable {
        let id: String
        let fecha: Date
        let precio: Double
        let compra: Bool
    }

    private var marcas: [Marca] {
        guard let cartera else { return [] }
        let abiertas = cartera.posiciones + cartera.cerradas.compactMap(\.posicion)
        let compras = abiertas.filter { $0.par == par }.map {
            Marca(id: "compra-\($0.fecha.timeIntervalSince1970)", fecha: $0.fecha, precio: $0.entrada, compra: true)
        }
        let ventas = cartera.cerradas.filter { $0.par == par }.compactMap { cierre -> Marca? in
            guard let precio = cierre.precioSalida else { return nil }
            return Marca(id: "venta-\(cierre.fecha.timeIntervalSince1970)", fecha: cierre.fecha, precio: precio, compra: false)
        }
        return compras + ventas
    }

    var body: some View {
        let seleccion = Array(velas.suffix(dias))
        let inicio = seleccion.first.map(fecha)
        let ordenes = marcas.filter { marca in
            guard let inicio else { return false }
            return marca.fecha >= inicio
        }
        let posiciones = cartera?.posiciones.filter { $0.par == par } ?? []
        let cierres = cartera?.cerradas.filter { $0.par == par } ?? []
        let realizado = cierres.reduce(0.0) { $0 + $1.ganancia }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(par) · \(fuente)").font(.headline)
                Spacer()
                Picker("Periodo", selection: $dias) {
                    Text("7 días").tag(7)
                    Text("30 días").tag(30)
                    Text("90 días").tag(90)
                }.pickerStyle(.segmented).frame(maxWidth: 245)
            }
            if let precioActual, let fechaPrecio {
                LabeledContent("Última cotización consultada", value: precio(precioActual))
                Text("Consulta a las \(fechaPrecio.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if seleccion.isEmpty {
                Text("Todavía no hay velas diarias para este par.").foregroundStyle(.secondary)
            } else {
                Toggle("Velas OHLC", isOn: $mostrarVelas).toggleStyle(.switch)
                SelectorIndicadoresGrafica(seleccion: $indicadores)
                Chart {
                    ForEach(seleccion, id: \.inicio) { vela in
                        if mostrarVelas, let maximo = vela.maximo, let minimo = vela.minimo {
                            let tono: Color = vela.cierre >= vela.apertura ? .green : .red
                            RuleMark(x: .value("Fecha", fecha(vela)), yStart: .value("Mínimo", minimo),
                                     yEnd: .value("Máximo", maximo)).foregroundStyle(tono)
                            BarMark(x: .value("Fecha", fecha(vela)),
                                    yStart: .value("Cuerpo inferior", min(vela.apertura, vela.cierre)),
                                    yEnd: .value("Cuerpo superior", max(vela.apertura, vela.cierre)),
                                    width: .fixed(5)).foregroundStyle(tono)
                        } else {
                            LineMark(x: .value("Fecha", fecha(vela)), y: .value("Cierre diario", vela.cierre))
                                .foregroundStyle(color)
                        }
                    }
                    SuperposicionIndicadores(velas: velas, dias: dias, seleccion: indicadores, alCierre: true)
                    ForEach(ordenes) { marca in
                        PointMark(x: .value("Fecha", marca.fecha), y: .value("Precio PAPER", marca.precio))
                            .foregroundStyle(marca.compra ? Color.green : Color.orange)
                            .symbolSize(52)
                            .accessibilityLabel(marca.compra ? "Compra PAPER" : "Venta PAPER")
                            .accessibilityValue(precio(marca.precio))
                    }
                    if let fechaSeleccionada {
                        RuleMark(x: .value("Fecha consultada", fechaSeleccionada))
                            .foregroundStyle(Color.secondary.opacity(0.5))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXSelection(value: $fechaSeleccionada)
                .frame(height: 330)
                .accessibilityLabel("Gráfica de precios diarios e indicadores de \(par)")
                if cartera != nil {
                    HStack(spacing: 14) {
                        Label("Compra PAPER", systemImage: "circle.fill").foregroundStyle(.green)
                        Label("Venta PAPER", systemImage: "circle.fill").foregroundStyle(.orange)
                    }.font(.caption)
                }
                if let fechaSeleccionada,
                   let vela = seleccion.min(by: { abs(fecha($0).timeIntervalSince(fechaSeleccionada)) < abs(fecha($1).timeIntervalSince(fechaSeleccionada)) }) {
                    Text("\(fecha(vela).formatted(date: .abbreviated, time: .omitted)) · Apertura \(precio(vela.apertura)) · Cierre \(precio(vela.cierre))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                let tecnicos = IndicadoresMercado(velas)
                Grid(alignment: .leading, horizontalSpacing: 16) {
                    GridRow {
                        Text("RSI Wilder 14")
                        Text(tecnicos.rsi.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—")
                        Text("MACD 12–26")
                        Text(tecnicos.macd.map(precio) ?? "—")
                    }
                    GridRow {
                        Text("Bollinger 20")
                        Text(tecnicos.bollinger.map { "\(precio($0.lowerBound)) a \(precio($0.upperBound))" } ?? "—")
                        Text("VWAP aproximado 20")
                        Text(tecnicos.vwap.map(precio) ?? "—")
                    }
                }.font(.caption).foregroundStyle(.secondary)
                Text("Volumen diario").font(.subheadline.weight(.semibold))
                Chart(seleccion, id: \.inicio) { vela in
                    BarMark(x: .value("Fecha", fecha(vela), unit: .day), y: .value("Volumen", vela.volumen))
                        .foregroundStyle(color.opacity(0.55))
                }
                .frame(height: 82)
                .accessibilityLabel("Volumen diario de \(par)")
            }
            if cartera != nil {
                LabeledContent("Pérdida o ganancia realizada PAPER", value: importePaper(realizado, signo: true))
            }
            if !posiciones.isEmpty {
                let marcado = precioActual ?? seleccion.last?.cierre
                LabeledContent("Pérdida o ganancia abierta PAPER",
                               value: marcado.map { actual in
                                   importePaper(posiciones.reduce(0) { $0 + $1.liquidacion(a: actual) - $1.costo }, signo: true)
                               } ?? "Pendiente")
                if precioActual == nil {
                    Text("Posición valorada al último cierre disponible.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func fecha(_ vela: Vela) -> Date {
        Date(timeIntervalSince1970: Double(vela.inicio + Modelo.dia) / 1_000)
    }

    private func precio(_ valor: Double) -> String {
        valor.formatted(.number.precision(.significantDigits(1...9))) + " USDT"
    }
}
