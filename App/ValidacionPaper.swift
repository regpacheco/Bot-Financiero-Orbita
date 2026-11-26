import Foundation

struct CalibracionPaper: Sendable {
    struct Punto: Identifiable, Sendable {
        let id: Int
        let pronosticada: Double
        let observada: Double
        let cantidad: Int
    }
    let brier: Double
    let puntos: [Punto]
}

struct CalibradorPaper: Codable, Sendable {
    private let media: Double
    private let escala: Double
    private var intercepto: Double
    private var pendiente = 0.0

    init(_ datos: [(pronostico: Double, ocurre: Bool)]) {
        let n = Double(max(datos.count, 1))
        media = datos.reduce(0) { $0 + $1.pronostico } / n
        let mediaLocal = media
        escala = max(1e-8, sqrt(datos.reduce(0) { $0 + pow($1.pronostico - mediaLocal, 2) } / n))
        let positivos = Double(datos.filter(\.ocurre).count)
        intercepto = log((positivos + 1) / (n - positivos + 1))
        for _ in 0..<80 {
            var error = 0.0
            var gradiente = 0.0
            for dato in datos {
                let x = min(8, max(-8, (dato.pronostico - media) / escala))
                let diferencia = predecir(dato.pronostico) - (dato.ocurre ? 1 : 0)
                error += diferencia
                gradiente += diferencia * x
            }
            intercepto -= 0.1 * error / n
            pendiente -= 0.1 * (gradiente / n + 0.01 * pendiente)
        }
    }

    func predecir(_ retorno: Double) -> Double {
        let x = min(8, max(-8, (retorno - media) / escala))
        return 1 / (1 + exp(-max(-40, min(40, intercepto + pendiente * x))))
    }

    func evaluar(_ datos: [(pronostico: Double, ocurre: Bool)]) -> CalibracionPaper {
        let probabilidades = datos.map { (predecir($0.pronostico), $0.ocurre ? 1.0 : 0.0) }
        let grupos = Dictionary(grouping: probabilidades) { min(9, Int($0.0 * 10)) }
        let puntos = grupos.keys.sorted().map { indice in
            let grupo = grupos[indice, default: []]
            return CalibracionPaper.Punto(id: indice,
                pronosticada: grupo.reduce(0) { $0 + $1.0 } / Double(grupo.count),
                observada: grupo.reduce(0) { $0 + $1.1 } / Double(grupo.count), cantidad: grupo.count)
        }
        let brier = probabilidades.reduce(0) { $0 + pow($1.0 - $1.1, 2) } / Double(max(probabilidades.count, 1))
        return CalibracionPaper(brier: brier, puntos: puntos)
    }
}

struct ReferenciasPaper: Sendable {
    let modelo: Double
    let mantener: Double
    let azar: Double
    let sma20: Double
}
