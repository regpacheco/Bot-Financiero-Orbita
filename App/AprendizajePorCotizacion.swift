import Foundation

struct AprendizajePorCotizacion {
    struct Memoria: Codable {
        var red = RedNeuronal(entradas: 4)
        var actualizaciones = 0
        var evaluados = 0
        var errorMedio: Double?
        var errorSinCambio: Double?
        var ultimoAjuste: Date?
    }

    private struct Prediccion {
        let entrada: [Double]
        let variacion: Double
    }

    private struct PrecioAnterior {
        let precio: Double
        let movimientos: [Double]
        let prediccion: Prediccion?
    }

    // La red trabaja con puntos básicos para mantener una escala adecuada.
    private static let escala = 10_000.0
    private var anteriores: [String: PrecioAnterior] = [:]
    private(set) var memoria: Memoria
    private(set) var ultimaMuestra: Date?

    init(memoria: Memoria = Memoria()) {
        self.memoria = memoria.red.valida(entradas: 4) ? memoria : Memoria()
    }

    func lectura(par: String) -> RedNeuronal.Lectura? {
        guard let prediccion = anteriores[par]?.prediccion else { return nil }
        return memoria.red.lectura(prediccion.entrada)
    }

    mutating func registrar(_ precios: [String: Double], en fecha: Date) {
        if let ultimaMuestra {
            let demora = fecha.timeIntervalSince(ultimaMuestra)
            guard demora > 0 else { return }
            if demora > 2.5 { anteriores.removeAll() }
        }
        ultimaMuestra = fecha

        var ejemplos: [([Double], Double)] = []
        var errores: [Double] = []
        var erroresSinCambio: [Double] = []
        var movimientos: [String: [Double]] = [:]
        for (par, precio) in precios {
            guard precio.isFinite, precio > 0, let anterior = anteriores[par] else { continue }
            let variacion = (precio / anterior.precio - 1) * Self.escala
            guard variacion.isFinite else { continue }
            movimientos[par] = Array((anterior.movimientos + [min(8, max(-8, variacion))]).suffix(3))
            if let prediccion = anterior.prediccion {
                ejemplos.append((prediccion.entrada, min(20, max(-20, variacion)) / RedNeuronal.escalaObjetivo))
                errores.append(abs(variacion - prediccion.variacion))
                erroresSinCambio.append(abs(variacion))
            }
        }

        if !ejemplos.isEmpty {
            let error = errores.reduce(0, +) / Double(errores.count)
            let referencia = erroresSinCambio.reduce(0, +) / Double(errores.count)
            memoria.errorMedio = memoria.errorMedio.map { $0 * 0.98 + error * 0.02 } ?? error
            memoria.errorSinCambio = memoria.errorSinCambio.map { $0 * 0.98 + referencia * 0.02 } ?? referencia
            memoria.red.aprenderLote(ejemplos)
            memoria.evaluados += ejemplos.count
            memoria.actualizaciones += 1
            memoria.ultimoAjuste = fecha
        }

        anteriores.removeAll(keepingCapacity: true)
        for (par, precio) in precios where precio.isFinite && precio > 0 {
            let historia = movimientos[par, default: []]
            var prediccion: Prediccion?
            if historia.count == 3 {
                let entrada = [1.0] + historia
                let variacion = memoria.red.pronosticar(entrada) * RedNeuronal.escalaObjetivo
                prediccion = Prediccion(entrada: entrada, variacion: variacion)
            }
            anteriores[par] = PrecioAnterior(precio: precio, movimientos: historia, prediccion: prediccion)
        }
    }
}
