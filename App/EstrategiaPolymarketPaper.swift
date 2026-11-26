import Foundation

struct PronosticoPolymarketPaper: Sendable {
    let cierrePrevio: Double
    let retornoDiario: Double
    let errorValidacion: Double
    let inicio: Date
    let spot: Double
    let fechaSpot: Date

    func probabilidad(umbral: Double, vencimiento: Date, ahora: Date) -> Double? {
        let fin = inicio.addingTimeInterval(86_400)
        let restante = vencimiento.timeIntervalSince(ahora)
        let jornadaRestante = fin.timeIntervalSince(ahora)
        guard inicio <= ahora, vencimiento <= fin, restante > 0, jornadaRestante > 0,
              (0...120).contains(ahora.timeIntervalSince(fechaSpot)), umbral.isFinite, umbral > 0,
              spot.isFinite, spot > 0, cierrePrevio.isFinite, cierrePrevio > 0,
              retornoDiario.isFinite, retornoDiario > -1, errorValidacion.isFinite, errorValidacion > 0 else { return nil }
        let cierreEstimado = cierrePrevio * (1 + retornoDiario)
        let centro = spot + (cierreEstimado - spot) * restante / jornadaRestante
        let desviacion = spot * errorValidacion * sqrt(restante / 86_400)
        guard centro.isFinite, desviacion.isFinite, desviacion > 0 else { return nil }
        return 0.5 * (1 + erf((centro - umbral) / (desviacion * sqrt(2))))
    }
}

enum EstrategiaPolymarketPaper {
    static let participaciones: Decimal = 5
    private static let ventajaMinima = 0.05
    private static let spreadMaximo = Decimal(string: "0.05")!

    static func umbral(de pregunta: String) -> Double? {
        guard pregunta.hasPrefix("Will the price of Bitcoin be above "),
              let rango = pregunta.range(of: #"\$[0-9][0-9,]*(\.[0-9]+)?"#, options: .regularExpression) else { return nil }
        return Double(pregunta[rango].dropFirst().replacingOccurrences(of: ",", with: ""))
    }

    static func ventajaCompra(probabilidad: Double, libro: LibroPolymarket) -> Double? {
        guard let oferta = libro.niveles(compra: true).first,
              let demanda = libro.niveles(compra: false).first,
              oferta.precio >= demanda.precio, oferta.precio - demanda.precio <= spreadMaximo,
              let costo = try? libro.total(cantidad: participaciones, compra: true) else { return nil }
        let ventaja = probabilidad - NSDecimalNumber(decimal: costo / participaciones).doubleValue
        return ventaja >= ventajaMinima ? ventaja : nil
    }

    static func cerrar(probabilidad: Double?, restante: TimeInterval, libro: LibroPolymarket, cantidad: Decimal) -> Bool {
        guard restante > 0, let total = try? libro.total(cantidad: cantidad, compra: false) else { return false }
        if restante <= 15 * 60 { return true }
        guard let probabilidad else { return false }
        return NSDecimalNumber(decimal: total / cantidad).doubleValue >= probabilidad
    }
}
