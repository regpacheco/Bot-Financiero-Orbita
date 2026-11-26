import Foundation

struct VotoPaper: Codable, Sendable, Identifiable {
    let rol: String
    let pronostico: Double
    let peso: Double
    let operacionesValidacion: Int
    let retornoMedioValidacion: Double?
    var id: String { rol }
}

struct CoordinadorPaper: Codable, Sendable {
    static let version = 1
    static let roles = ["Red neuronal", "Analista lineal", "Técnico SMA20", "Sentimiento · amplitud"]
    static let piso = 0.10

    struct BalanceAgente: Codable, Sendable {
        let peso: Double
        let operaciones: Int
        let retornoMedio: Double?
    }

    let agentes: [BalanceAgente]

    init(validacion: [(pronosticos: [Double], retornoOperable: Double)], umbral: Double, costo: Double) {
        let costos = (1 - costo) / (1 + costo)
        let muestras = Self.roles.indices.map { indice in
            validacion.compactMap { fila -> Double? in
                guard fila.pronosticos.count == Self.roles.count,
                      fila.pronosticos[indice].isFinite, fila.pronosticos[indice] >= umbral,
                      fila.retornoOperable.isFinite else { return nil }
                return (1 + fila.retornoOperable) * costos - 1
            }
        }
        let puntuaciones = muestras.map { salidas in
            // Veinte observaciones neutras reducen el peso de rachas pequeñas.
            let media = salidas.reduce(0, +) / Double(salidas.count + 20)
            return exp(min(4, max(-4, media / 0.01)))
        }
        let total = puntuaciones.reduce(0, +)
        agentes = zip(muestras, puntuaciones).map { salidas, score in
            BalanceAgente(peso: Self.piso + (1 - Self.piso * Double(Self.roles.count)) * score / total,
                          operaciones: salidas.count,
                          retornoMedio: salidas.isEmpty ? nil : salidas.reduce(0, +) / Double(salidas.count))
        }
    }

    static func amplitud(_ retornosCerrados: [Double]) -> Double {
        guard !retornosCerrados.isEmpty else { return 0 }
        let suma = retornosCerrados.reduce(0.0) { total, cambio in
            total + (cambio > 0 ? 1 : cambio < 0 ? -1 : 0)
        }
        return 0.008 * suma / Double(retornosCerrados.count)
    }

    static func proyecciones(red: Double, lineal: Double, distanciaSMA: Double, amplitud: Double) -> [Double] {
        [red, lineal, min(0.02, max(-0.02, distanciaSMA * 0.25)), amplitud]
    }

    func combinar(_ pronosticos: [Double]) -> (retorno: Double, votos: [VotoPaper]) {
        guard pronosticos.count == Self.roles.count, agentes.count == Self.roles.count,
              pronosticos.allSatisfy(\.isFinite) else { return (.nan, []) }
        let votos = Self.roles.indices.map { i in
            VotoPaper(rol: Self.roles[i], pronostico: pronosticos[i], peso: agentes[i].peso,
                      operacionesValidacion: agentes[i].operaciones, retornoMedioValidacion: agentes[i].retornoMedio)
        }
        return (votos.reduce(0) { $0 + $1.pronostico * $1.peso }, votos)
    }
}
