import Foundation

struct MetricasPaper: Sendable {
    let acierto: Double?
    let expectativa: Double?
    let factor: Double?
    let caida: Double
    let sharpe: Double?
    let wilson: ClosedRange<Double>?

    init(cierres: [Double], curva: [PuntoCapital]) {
        let ganancias = cierres.filter { $0 > 0 }
        let perdidas = -cierres.filter { $0 < 0 }.reduce(0, +)
        let n = Double(cierres.count)
        acierto = n > 0 ? Double(ganancias.count) / n : nil
        expectativa = n > 0 ? cierres.reduce(0, +) / n : nil
        factor = perdidas > 0 ? ganancias.reduce(0, +) / perdidas : nil
        var pico = Modelo.capitalInicial
        var maxima = 0.0
        for punto in curva {
            pico = max(pico, punto.saldo)
            maxima = max(maxima, 1 - punto.saldo / pico)
        }
        caida = maxima
        let saldos = [Modelo.capitalInicial] + curva.map(\.saldo)
        let retornos = zip(saldos, saldos.dropFirst()).compactMap { anterior, actual in
            anterior > 0 ? actual / anterior - 1 : nil
        }
        let cantidad = Double(retornos.count)
        if cantidad > 1 {
            let media = retornos.reduce(0, +) / cantidad
            let desviacion = sqrt(retornos.reduce(0) { $0 + pow($1 - media, 2) } / (cantidad - 1))
            sharpe = desviacion > 0 ? media / desviacion * sqrt(365) : nil
        } else { sharpe = nil }
        if let acierto {
            let z = 1.96
            let ajuste = 1 + z * z / n
            let centro = (acierto + z * z / (2 * n)) / ajuste
            let margen = z * sqrt((acierto * (1 - acierto) + z * z / (4 * n)) / n) / ajuste
            wilson = max(0, centro - margen)...min(1, centro + margen)
        } else { wilson = nil }
    }
}
