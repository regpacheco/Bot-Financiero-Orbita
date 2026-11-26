import Foundation

struct IndicadoresMercado {
    let rsi: Double?
    let macd: Double?
    let bollinger: ClosedRange<Double>?
    let vwap: Double?

    init(_ velas: [Vela]) {
        let cierres = velas.map(\.cierre)
        rsi = Self.rsiWilder(cierres)
        if let corta = Self.ema(cierres, periodos: 12), let larga = Self.ema(cierres, periodos: 26) {
            macd = corta - larga
        } else { macd = nil }
        let ventana = cierres.suffix(20)
        if ventana.count == 20 {
            let media = ventana.reduce(0, +) / 20
            let desviacion = sqrt(ventana.reduce(0) { $0 + pow($1 - media, 2) } / 20)
            bollinger = (media - 2 * desviacion)...(media + 2 * desviacion)
        } else { bollinger = nil }
        let recientes = velas.suffix(20)
        let volumen = recientes.reduce(0) { $0 + $1.volumen }
        if recientes.count == 20, volumen > 0, recientes.allSatisfy({ $0.maximo != nil && $0.minimo != nil }) {
            vwap = recientes.reduce(0) { total, vela in
                total + ((vela.maximo! + vela.minimo! + vela.cierre) / 3) * vela.volumen
            } / volumen
        } else { vwap = nil }
    }

    static func atr14(_ velas: [Vela], hasta indice: Int) -> Double? {
        guard indice >= 14, velas.indices.contains(indice) else { return nil }
        var suma = 0.0
        for i in (indice - 13)...indice {
            let vela = velas[i]
            guard let maximo = vela.maximo, let minimo = vela.minimo else { return nil }
            let anterior = velas[i - 1].cierre
            suma += max(maximo - minimo, abs(maximo - anterior), abs(minimo - anterior))
        }
        return suma / 14
    }

    static func ema(_ valores: [Double], periodos: Int) -> Double? {
        guard periodos > 0, valores.count >= periodos else { return nil }
        let inicio = valores.prefix(periodos).reduce(0, +) / Double(periodos)
        let alpha = 2 / Double(periodos + 1)
        return valores.dropFirst(periodos).reduce(inicio) { $0 + alpha * ($1 - $0) }
    }

    static func rsiWilder(_ precios: [Double], periodos: Int = 14) -> Double? {
        guard periodos > 0, precios.count > periodos else { return nil }
        let dif = zip(precios, precios.dropFirst()).map { $1 - $0 }
        let inicio = dif.prefix(periodos)
        let n = Double(periodos)
        var ganancias = inicio.reduce(0) { $0 + max($1, 0) } / n
        var perdidas = inicio.reduce(0) { $0 + max(-$1, 0) } / n
        for valor in dif.dropFirst(periodos) {
            ganancias = (ganancias * (n - 1) + max(valor, 0)) / n
            perdidas = (perdidas * (n - 1) + max(-valor, 0)) / n
        }
        if perdidas == 0 { return ganancias == 0 ? 50 : 100 }
        return 100 - 100 / (1 + ganancias / perdidas)
    }
}
