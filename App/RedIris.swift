import Foundation

struct RedIris {
    static let tamanos = [4, 8, 6, 3]
    static let clases = ["Setosa", "Versicolor", "Virginica"]
    private(set) var pesos: [[Double]]
    private var sesgos = [Array(repeating: 0.0, count: 8), Array(repeating: 0.0, count: 6), Array(repeating: 0.0, count: 3)]
    private var medias = Array(repeating: 0.0, count: 4)
    private var escalas = Array(repeating: 1.0, count: 4)

    init() {
        var estado: UInt64 = 42
        pesos = (0..<3).map { capa in
            let amplitud = sqrt(6.0 / Double(Self.tamanos[capa] + Self.tamanos[capa + 1]))
            return (0..<(Self.tamanos[capa] * Self.tamanos[capa + 1])).map { _ in
                estado = estado &* 6364136223846793005 &+ 1
                return (Double(estado >> 32) / 4294967296 * 2 - 1) * amplitud
            }
        }
    }

    func flujo(_ medidas: [Double]) -> [[Double]] {
        var capas = [medidas.indices.map { (medidas[$0] - medias[$0]) / escalas[$0] }]
        for c in pesos.indices {
            let entrada = capas[c]
            let valores = sesgos[c].indices.map { j in
                entrada.indices.reduce(sesgos[c][j]) { $0 + entrada[$1] * pesos[c][j * entrada.count + $1] }
            }
            if c == 2 {
                let maximo = valores.max() ?? 0
                let exponenciales = valores.map { exp($0 - maximo) }
                let total = exponenciales.reduce(0, +)
                capas.append(exponenciales.map { $0 / total })
            } else {
                capas.append(valores.map { max(0, $0) })
            }
        }
        return capas
    }

    struct Resultado {
        let red: RedIris
        let perdida: [Double]
        let aciertos: Int
        let prueba: Int
    }

    static func entrenar() -> Resultado {
        let filas = datos.split(whereSeparator: \.isNewline).compactMap { linea -> ([Double], Int)? in
            let campos = linea.split(separator: ",")
            guard campos.count == 5, let clase = Int(campos[4]) else { return nil }
            return (campos.prefix(4).compactMap { Double($0) }, clase)
        }
        let entreno = filas.enumerated().filter { $0.offset % 5 != 0 }.map(\.element)
        let prueba = filas.enumerated().filter { $0.offset % 5 == 0 }.map(\.element)
        var red = RedIris()
        for j in 0..<4 {
            let media = entreno.reduce(0.0) { $0 + $1.0[j] } / Double(entreno.count)
            red.medias[j] = media
            red.escalas[j] = sqrt(entreno.reduce(0.0) { $0 + pow($1.0[j] - media, 2) } / Double(entreno.count))
        }
        var mP = red.pesos.map { $0.map { _ in 0.0 } }
        var vP = mP
        var mS = red.sesgos.map { $0.map { _ in 0.0 } }
        var vS = mS
        var historial: [Double] = []
        for epoca in 1...220 {
            var gP = red.pesos.map { $0.map { _ in 0.0 } }
            var gS = red.sesgos.map { $0.map { _ in 0.0 } }
            var perdida = 0.0
            for (medidas, clase) in entreno {
                let flujo = red.flujo(medidas)
                perdida -= log(max(1e-15, flujo[3][clase]))
                var delta = flujo[3]
                delta[clase] -= 1
                for c in (0..<3).reversed() {
                    for j in delta.indices {
                        gS[c][j] += delta[j]
                        for i in flujo[c].indices {
                            gP[c][j * flujo[c].count + i] += delta[j] * flujo[c][i]
                        }
                    }
                    if c > 0 {
                        let posterior = delta
                        delta = flujo[c].indices.map { i in
                            guard flujo[c][i] > 0 else { return 0 }
                            return posterior.indices.reduce(0.0) { $0 + posterior[$1] * red.pesos[c][$1 * flujo[c].count + i] }
                        }
                    }
                }
            }
            historial.append(perdida / Double(entreno.count))
            func adam(_ valores: inout [Double], gradiente: [Double], m: inout [Double], v: inout [Double]) {
                for i in valores.indices {
                    let g = gradiente[i] / Double(entreno.count)
                    m[i] = 0.9 * m[i] + 0.1 * g
                    v[i] = 0.999 * v[i] + 0.001 * g * g
                    let media = m[i] / (1 - pow(0.9, Double(epoca)))
                    let varianza = v[i] / (1 - pow(0.999, Double(epoca)))
                    valores[i] -= 0.015 * media / (sqrt(varianza) + 1e-8)
                }
            }
            for c in 0..<3 {
                adam(&red.pesos[c], gradiente: gP[c], m: &mP[c], v: &vP[c])
                adam(&red.sesgos[c], gradiente: gS[c], m: &mS[c], v: &vS[c])
            }
        }
        let aciertos = prueba.filter { medidas, clase in
            let p = red.flujo(medidas)[3]
            return p.indices.max { p[$0] < p[$1] } == clase
        }.count
        return Resultado(red: red, perdida: historial, aciertos: aciertos, prueba: prueba.count)
    }

    // Fisher, R. A. (1936). Iris. UCI Machine Learning Repository, CC BY 4.0.
    // https://doi.org/10.24432/C56C76. Clases codificadas como 0, 1 y 2.
    private static let datos = """
    5.1,3.5,1.4,0.2,0
    4.9,3.0,1.4,0.2,0
    4.7,3.2,1.3,0.2,0
    4.6,3.1,1.5,0.2,0
    5.0,3.6,1.4,0.2,0
    5.4,3.9,1.7,0.4,0
    4.6,3.4,1.4,0.3,0
    5.0,3.4,1.5,0.2,0
    4.4,2.9,1.4,0.2,0
    4.9,3.1,1.5,0.1,0
    5.4,3.7,1.5,0.2,0
    4.8,3.4,1.6,0.2,0
    4.8,3.0,1.4,0.1,0
    4.3,3.0,1.1,0.1,0
    5.8,4.0,1.2,0.2,0
    5.7,4.4,1.5,0.4,0
    5.4,3.9,1.3,0.4,0
    5.1,3.5,1.4,0.3,0
    5.7,3.8,1.7,0.3,0
    5.1,3.8,1.5,0.3,0
    5.4,3.4,1.7,0.2,0
    5.1,3.7,1.5,0.4,0
    4.6,3.6,1.0,0.2,0
    5.1,3.3,1.7,0.5,0
    4.8,3.4,1.9,0.2,0
    5.0,3.0,1.6,0.2,0
    5.0,3.4,1.6,0.4,0
    5.2,3.5,1.5,0.2,0
    5.2,3.4,1.4,0.2,0
    4.7,3.2,1.6,0.2,0
    4.8,3.1,1.6,0.2,0
    5.4,3.4,1.5,0.4,0
    5.2,4.1,1.5,0.1,0
    5.5,4.2,1.4,0.2,0
    4.9,3.1,1.5,0.1,0
    5.0,3.2,1.2,0.2,0
    5.5,3.5,1.3,0.2,0
    4.9,3.1,1.5,0.1,0
    4.4,3.0,1.3,0.2,0
    5.1,3.4,1.5,0.2,0
    5.0,3.5,1.3,0.3,0
    4.5,2.3,1.3,0.3,0
    4.4,3.2,1.3,0.2,0
    5.0,3.5,1.6,0.6,0
    5.1,3.8,1.9,0.4,0
    4.8,3.0,1.4,0.3,0
    5.1,3.8,1.6,0.2,0
    4.6,3.2,1.4,0.2,0
    5.3,3.7,1.5,0.2,0
    5.0,3.3,1.4,0.2,0
    7.0,3.2,4.7,1.4,1
    6.4,3.2,4.5,1.5,1
    6.9,3.1,4.9,1.5,1
    5.5,2.3,4.0,1.3,1
    6.5,2.8,4.6,1.5,1
    5.7,2.8,4.5,1.3,1
    6.3,3.3,4.7,1.6,1
    4.9,2.4,3.3,1.0,1
    6.6,2.9,4.6,1.3,1
    5.2,2.7,3.9,1.4,1
    5.0,2.0,3.5,1.0,1
    5.9,3.0,4.2,1.5,1
    6.0,2.2,4.0,1.0,1
    6.1,2.9,4.7,1.4,1
    5.6,2.9,3.6,1.3,1
    6.7,3.1,4.4,1.4,1
    5.6,3.0,4.5,1.5,1
    5.8,2.7,4.1,1.0,1
    6.2,2.2,4.5,1.5,1
    5.6,2.5,3.9,1.1,1
    5.9,3.2,4.8,1.8,1
    6.1,2.8,4.0,1.3,1
    6.3,2.5,4.9,1.5,1
    6.1,2.8,4.7,1.2,1
    6.4,2.9,4.3,1.3,1
    6.6,3.0,4.4,1.4,1
    6.8,2.8,4.8,1.4,1
    6.7,3.0,5.0,1.7,1
    6.0,2.9,4.5,1.5,1
    5.7,2.6,3.5,1.0,1
    5.5,2.4,3.8,1.1,1
    5.5,2.4,3.7,1.0,1
    5.8,2.7,3.9,1.2,1
    6.0,2.7,5.1,1.6,1
    5.4,3.0,4.5,1.5,1
    6.0,3.4,4.5,1.6,1
    6.7,3.1,4.7,1.5,1
    6.3,2.3,4.4,1.3,1
    5.6,3.0,4.1,1.3,1
    5.5,2.5,4.0,1.3,1
    5.5,2.6,4.4,1.2,1
    6.1,3.0,4.6,1.4,1
    5.8,2.6,4.0,1.2,1
    5.0,2.3,3.3,1.0,1
    5.6,2.7,4.2,1.3,1
    5.7,3.0,4.2,1.2,1
    5.7,2.9,4.2,1.3,1
    6.2,2.9,4.3,1.3,1
    5.1,2.5,3.0,1.1,1
    5.7,2.8,4.1,1.3,1
    6.3,3.3,6.0,2.5,2
    5.8,2.7,5.1,1.9,2
    7.1,3.0,5.9,2.1,2
    6.3,2.9,5.6,1.8,2
    6.5,3.0,5.8,2.2,2
    7.6,3.0,6.6,2.1,2
    4.9,2.5,4.5,1.7,2
    7.3,2.9,6.3,1.8,2
    6.7,2.5,5.8,1.8,2
    7.2,3.6,6.1,2.5,2
    6.5,3.2,5.1,2.0,2
    6.4,2.7,5.3,1.9,2
    6.8,3.0,5.5,2.1,2
    5.7,2.5,5.0,2.0,2
    5.8,2.8,5.1,2.4,2
    6.4,3.2,5.3,2.3,2
    6.5,3.0,5.5,1.8,2
    7.7,3.8,6.7,2.2,2
    7.7,2.6,6.9,2.3,2
    6.0,2.2,5.0,1.5,2
    6.9,3.2,5.7,2.3,2
    5.6,2.8,4.9,2.0,2
    7.7,2.8,6.7,2.0,2
    6.3,2.7,4.9,1.8,2
    6.7,3.3,5.7,2.1,2
    7.2,3.2,6.0,1.8,2
    6.2,2.8,4.8,1.8,2
    6.1,3.0,4.9,1.8,2
    6.4,2.8,5.6,2.1,2
    7.2,3.0,5.8,1.6,2
    7.4,2.8,6.1,1.9,2
    7.9,3.8,6.4,2.0,2
    6.4,2.8,5.6,2.2,2
    6.3,2.8,5.1,1.5,2
    6.1,2.6,5.6,1.4,2
    7.7,3.0,6.1,2.3,2
    6.3,3.4,5.6,2.4,2
    6.4,3.1,5.5,1.8,2
    6.0,3.0,4.8,1.8,2
    6.9,3.1,5.4,2.1,2
    6.7,3.1,5.6,2.4,2
    6.9,3.1,5.1,2.3,2
    5.8,2.7,5.1,1.9,2
    6.8,3.2,5.9,2.3,2
    6.7,3.3,5.7,2.5,2
    6.7,3.0,5.2,2.3,2
    6.3,2.5,5.0,1.9,2
    6.5,3.0,5.2,2.0,2
    6.2,3.4,5.4,2.3,2
    5.9,3.0,5.1,1.8,2
    """
}
