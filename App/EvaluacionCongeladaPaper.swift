import Foundation

struct EvaluacionCongeladaPaper: Codable, Sendable {
    var version = CoordinadorPaper.version
    let calibrador: CalibradorPaper
    let coordinador: CoordinadorPaper
    let aprendizaje: Aprendizaje
    let mediasLineales: [Double]
    let escalasLineales: [Double]
    let pesosLineales: [Double]
    let umbral: Double
    let cupo: Int
    let universo: [String]
    let ultimaVela: Int64

    static let jornadasReservadas = 14

    struct Reporte: Encodable {
        let primeraVelaObjetivoUTC: Date
        let ultimaVelaObjetivoUTC: Date
        let ejemplos: Int
        let rmse: Double
        let rmseCero: Double
        let brier: Double
        let retornoNetoPaper: Double
        let aperturas: Int
        let cierres: Int
    }

    func validar(futuro: [String: [Vela]]) throws -> Reporte {
        guard version == CoordinadorPaper.version, !universo.isEmpty, cupo > 0,
              mediasLineales.count == 22, escalasLineales.count == 22, pesosLineales.count == 23,
              aprendizaje.medias.count == 22, aprendizaje.escalas.count == 22 else {
            throw ErrorProyecto.datos("El modelo congelado no coincide con la versión de la estrategia.")
        }
        let objetivos = (1...Self.jornadasReservadas).map { ultimaVela + Int64($0) * Modelo.dia }
        let tablas = futuro.mapValues { serie in Dictionary(serie.enumerated().map { ($0.element.inicio, $0.offset) },
                                                          uniquingKeysWith: { primero, _ in primero }) }
        guard let final = objetivos.last, universo.allSatisfy({ tablas[$0]?[final] != nil }) else {
            throw ErrorProyecto.datos("Aún faltan velas cerradas del periodo reservado o pares del universo congelado.")
        }
        var cartera = Cartera()
        var compras = 0
        var saldoFinal = Modelo.capitalInicial
        var muestras: [(pronostico: Double, ocurre: Bool)] = []
        var cuadrado = 0.0
        var cero = 0.0
        for objetivo in objetivos {
            var filas: [(par: String, rasgos: [Double], conocida: Vela, futura: Vela, atr: Double?)] = []
            for par in universo {
                guard let serie = futuro[par], let i = tablas[par]?[objetivo - Modelo.dia],
                      let siguiente = tablas[par]?[objetivo], siguiente == i + 1, i >= 20,
                      serie[i].inicio - serie[i - 20].inicio == 20 * Modelo.dia else {
                    throw ErrorProyecto.datos("El periodo reservado contiene huecos en \(par).")
                }
                filas.append((par, Modelo.rasgos(serie, indice: i), serie[i], serie[siguiente], IndicadoresMercado.atr14(serie, hasta: i)))
            }
            let amplitud = CoordinadorPaper.amplitud(filas.map { $0.rasgos[19] })
            var ordenadas: [Senal] = []
            for fila in filas {
                let entradaRed = normalizar(fila.rasgos, medias: aprendizaje.medias, escalas: aprendizaje.escalas)
                let entradaLineal = normalizar(fila.rasgos, medias: mediasLineales, escalas: escalasLineales)
                let salida = CoordinadorPaper.proyecciones(red: aprendizaje.red.pronosticar(entradaRed),
                    lineal: zip(pesosLineales, entradaLineal).reduce(0) { $0 + $1.0 * $1.1 },
                    distanciaSMA: fila.rasgos[20], amplitud: amplitud)
                let p = coordinador.combinar(salida).retorno
                let observado = fila.futura.cierre / fila.conocida.cierre - 1
                cuadrado += pow(p - observado, 2)
                cero += pow(observado, 2)
                muestras.append((p, observado >= umbral))
                ordenadas.append(Senal(par: fila.par, precio: fila.conocida.cierre, pronostico: p, atr: fila.atr))
            }
            ordenadas.sort { primero, segundo in
                primero.pronostico == segundo.pronostico ? primero.par < segundo.par : primero.pronostico > segundo.pronostico
            }
            let aperturas = Dictionary(uniqueKeysWithValues: filas.map { ($0.par, $0.futura.apertura) })
            let mark = Dictionary(uniqueKeysWithValues: filas.map { ($0.par, $0.futura.cierre) })
            let fecha = Date(timeIntervalSince1970: Double(objetivo) / 1_000)
            let ciclo = try cartera.ejecutarBot(jornada: fecha, senales: ordenadas, precios: aperturas,
                                               umbral: umbral, limite: cupo, fechaEjecucion: fecha)
            compras += ciclo.aperturas
            saldoFinal = cartera.posiciones.reduce(cartera.saldo) { $0 + $1.liquidacion(a: mark[$1.par] ?? $1.entrada) }
        }
        return Reporte(primeraVelaObjetivoUTC: Date(timeIntervalSince1970: Double(ultimaVela + Modelo.dia) / 1_000),
                       ultimaVelaObjetivoUTC: Date(timeIntervalSince1970: Double(final) / 1_000),
                       ejemplos: muestras.count, rmse: sqrt(cuadrado / Double(muestras.count)),
                       rmseCero: sqrt(cero / Double(muestras.count)), brier: calibrador.evaluar(muestras).brier,
                       retornoNetoPaper: saldoFinal / Modelo.capitalInicial - 1, aperturas: compras, cierres: cartera.cerradas.count)
    }

    private func normalizar(_ valores: [Double], medias: [Double], escalas: [Double]) -> [Double] {
        [1] + valores.indices.map { min(8, max(-8, (valores[$0] - medias[$0]) / escalas[$0])) }
    }
}
