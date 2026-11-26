import SwiftUI
import Charts

struct GraficaValidacion: View {
    let perdidas: [Double]
    let mejorEpoca: Int
    let color: Color

    var body: some View {
        Chart(perdidas.indices, id: \.self) { epoca in
            LineMark(x: .value("Época", epoca),
                     y: .value("MSE de validación", perdidas[epoca] * 10_000))
                .foregroundStyle(color)
            if epoca == mejorEpoca {
                PointMark(x: .value("Época", epoca),
                          y: .value("MSE de validación", perdidas[epoca] * 10_000))
                    .foregroundStyle(.green)
            }
        }
        .chartXAxisLabel("Época")
        .chartYAxisLabel("MSE (pp²)")
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 150)
    }
}
