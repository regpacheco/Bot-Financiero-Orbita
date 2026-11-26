import SwiftUI
import Charts

struct RendimientoPaper: View {
    let cartera: Cartera
    let precios: [String: Double]
    let fondo: Color

    var body: some View {
        let ganancias = cartera.cerradas.reduce(0.0) { $0 + $1.ganancia }
        let valoraciones = cartera.posiciones.compactMap { posicion in
            precios[posicion.par].map { posicion.liquidacion(a: $0) }
        }
        let completo = valoraciones.count == cartera.posiciones.count
        let valor = valoraciones.reduce(0, +)
        let costo = cartera.posiciones.reduce(0.0) { $0 + $1.costo }

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
            tarjeta("Saldo disponible", importePaper(cartera.saldo))
            tarjeta("Ganancia o pérdida realizada", importePaper(ganancias, signo: true),
                    color: ganancias < 0 ? .orange : .green)
            tarjeta("Patrimonio estimado", completo ? importePaper(cartera.saldo + valor) : "Pendiente")
            tarjeta("Resultado en posiciones abiertas", completo ? importePaper(valor - costo, signo: true) : "Pendiente",
                    color: completo ? (valor < costo ? .orange : .green) : .secondary)
            tarjeta("Ganancia o pérdida total PAPER",
                    completo ? importePaper(ganancias + valor - costo, signo: true) : "Pendiente",
                    color: completo ? (ganancias + valor - costo < 0 ? .orange : .green) : .secondary)
            tarjeta("Posiciones abiertas", String(cartera.posiciones.count))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resumen de la cartera PAPER")
    }

    private func tarjeta(_ titulo: String, _ valor: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titulo).font(.subheadline).foregroundStyle(.secondary)
            Text(valor).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .padding(12)
        .background(fondo, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

struct GraficaCierresPaper: View {
    let cierres: [Cartera.Cierre]
    let color: Color

    var body: some View {
        let acumulado = cierres.reversed().reduce(into: [0.0]) { puntos, cierre in
            let anterior = puntos[puntos.count - 1]
            puntos.append(anterior + cierre.ganancia)
        }
        Chart(acumulado.indices, id: \.self) { indice in
            LineMark(x: .value("Cierre", indice), y: .value("Resultado acumulado", acumulado[indice]))
                .foregroundStyle(color)
        }
        .chartXAxisLabel("Número de cierres")
        .chartYAxisLabel("USDT")
        .frame(height: 150)
    }
}

struct MovimientosPaper: View {
    let carteras: [(fuente: String, cartera: Cartera)]
    @State private var visibles = 30

    private struct Movimiento: Identifiable {
        let id: String
        let titulo: String
        let fuente: String
        let fecha: Date
        let precio: Double?
        let resultado: Double?
        let motivo: String?
    }

    private var movimientos: [Movimiento] {
        let filas = carteras.flatMap { fuente, cartera -> [Movimiento] in
            let aperturas = cartera.posiciones + cartera.cerradas.compactMap(\.posicion)
            let compras = aperturas.map { posicion in
                Movimiento(id: "\(fuente)-apertura-\(posicion.par)-\(posicion.fecha.timeIntervalSince1970)",
                           titulo: "Apertura · \(posicion.par)", fuente: fuente, fecha: posicion.fecha,
                           precio: posicion.entrada, resultado: nil, motivo: nil)
            }
            let ventas = cartera.cerradas.reversed().enumerated().map { indice, cierre in
                Movimiento(id: "\(fuente)-cierre-\(indice)", titulo: "Cierre · \(cierre.par)", fuente: fuente,
                           fecha: cierre.fecha, precio: cierre.precioSalida, resultado: cierre.ganancia, motivo: cierre.motivo)
            }
            return compras + ventas
        }
        return filas.sorted { $0.fecha == $1.fecha ? $0.id < $1.id : $0.fecha > $1.fecha }
    }

    var body: some View {
        let filas = movimientos
        if filas.isEmpty {
            Text("Aquí aparecerán las aperturas y los cierres PAPER.").foregroundStyle(.secondary)
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(filas.prefix(visibles)) { movimiento in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(movimiento.titulo).font(.headline)
                            Text(movimiento.fuente + "  ·  " + movimiento.fecha.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            if let motivo = movimiento.motivo {
                                Text(motivo).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            if let neto = movimiento.resultado {
                                Text(importePaper(neto, signo: true))
                                    .foregroundStyle(neto < 0 ? Color.orange : Color.green)
                            }
                            if let precio = movimiento.precio {
                                Text(precio.formatted(.number.precision(.significantDigits(1...9))) + " USDT")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.monospacedDigit()
                    }
                    Divider()
                }
                if filas.count > visibles {
                    Button("Ver movimientos anteriores") { visibles += 30 }
                }
            }
        }
    }
}

func importePaper(_ valor: Double, signo: Bool = false) -> String {
    (signo && valor > 0 ? "+" : "")
    + valor.formatted(.number.precision(.fractionLength(2))) + " USDT"
}
