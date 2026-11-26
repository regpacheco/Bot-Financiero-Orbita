import Foundation

struct RevisionPronosticos: Codable, Sendable {
    private struct Pronostico: Codable, Sendable {
        let par: String
        let jornada: Int64
        let cierre: Double
        let rasgos: [Double]
        let estimado: Double
        var observado: Double?
    }

    private var pronosticos: [Pronostico] = []
    private var ultimaValidacion: Int64?
    private(set) var aprendizaje: Aprendizaje?
    private(set) var perdida: [Double] = []
    private(set) var epoca = 0
    private(set) var neuronasAgregadas = 0

    var evaluados: Int { pronosticos.reduce(0) { $0 + ($1.observado == nil ? 0 : 1) } }

    var errorMedio: Double? {
        let errores = pronosticos.compactMap { fila in fila.observado.map { abs($0 - fila.estimado) } }
        guard !errores.isEmpty else { return nil }
        return errores.reduce(0, +) / Double(errores.count)
    }

    mutating func revisar(mercado: [String: [Vela]], evaluacion: Evaluacion) throws {
        let jornada = Int64(evaluacion.fecha.timeIntervalSince1970 * 1_000)
        let cierres = mercado.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.inicio, $0.cierre) }) }
        for i in pronosticos.indices {
            let fila = pronosticos[i]
            guard fila.jornada < jornada, fila.observado == nil,
                  let cierre = cierres[fila.par]?[fila.jornada] else { continue }
            pronosticos[i].observado = cierre / fila.cierre - 1
        }
        pronosticos.removeAll { $0.jornada < jornada - 45 * Modelo.dia }
        let base = aprendizaje ?? evaluacion.aprendizaje
        let resueltos = pronosticos.filter { $0.jornada < jornada && $0.observado != nil }
        let dias = Set(resueltos.map(\.jornada)).sorted()
        if dias.count >= 7, let ultimo = dias.last, (ultimaValidacion.map { $0 < ultimo } ?? true) {
            let desdeValidacion = dias[dias.count - 2]
            let entrenamiento = resueltos.filter { $0.jornada < desdeValidacion }
            let validacion = resueltos.filter { $0.jornada >= desdeValidacion }
            func ejemplos(_ filas: [Pronostico]) -> [([Double], Double)] {
                filas.compactMap { fila in
                    fila.observado.map { (normalizar(fila.rasgos, con: base), $0) }
                }
            }
            let ajuste = try RedNeuronal.entrenar(tr: ejemplos(entrenamiento),
                                                  va: ejemplos(validacion), inicial: base.red)
            aprendizaje = Aprendizaje(red: ajuste.red, medias: base.medias, escalas: base.escalas,
                                        ultimaValidacion: ultimo, sesiones: (aprendizaje?.sesiones ?? 0) + 1)
            perdida = ajuste.perdida
            epoca = ajuste.epoca
            neuronasAgregadas = ajuste.red.neuronas - base.red.neuronas
            ultimaValidacion = ultimo
        }

        let registrados = Set(pronosticos.filter { $0.jornada == jornada }.map(\.par))
        for senal in evaluacion.senales where !registrados.contains(senal.par) {
            guard let serie = mercado[senal.par], serie.count > 20 else { continue }
            let rasgos = Modelo.rasgos(serie, indice: serie.count - 1)
            pronosticos.append(Pronostico(par: senal.par, jornada: jornada, cierre: senal.precio,
                                         rasgos: rasgos, estimado: senal.pronostico))
        }
    }

    private func normalizar(_ rasgos: [Double], con modelo: Aprendizaje) -> [Double] {
        [1] + rasgos.indices.map { min(8, max(-8, (rasgos[$0] - modelo.medias[$0]) / modelo.escalas[$0])) }
    }
}
