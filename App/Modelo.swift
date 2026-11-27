import Foundation

struct Vela: Codable, Sendable {
    let inicio: Int64
    let apertura: Double
    let cierre: Double
    let volumen: Double
    var maximo: Double? = nil
    var minimo: Double? = nil
}

struct Senal: Identifiable, Sendable {
    var id: String { par }
    let par: String
    let precio: Double
    let pronostico: Double
    var probabilidadUmbral: Double? = nil
    var votos: [VotoPaper] = []
    var atr: Double? = nil
}

struct Operacion: Identifiable, Sendable {
    var id: String { "\(fecha)-\(par)" }
    let fecha: Int64
    let par: String
    let pronostico: Double
    let neto: Double
}

struct PuntoCapital: Identifiable, Sendable {
    var id: Date { fecha }
    let fecha: Date
    let saldo: Double
}

struct DecisionBot: Codable, Identifiable, Sendable {
    var id: String { par }
    let par: String
    let precio: Double
    let pronostico: Double
    let motivo: String
    let apertura: Double?
    let cierre: Double?
    let neto: Double?
    var aprobada: Bool { motivo == "Dentro del umbral y del cupo" }
}

struct JornadaBot: Codable, Identifiable, Sendable {
    var id: Date { fecha }
    let fecha: Date
    let decisiones: [DecisionBot]
    let patrimonio: Double?
    let umbral: Double
    let cupo: Int
}

struct SimulacionPaper: Sendable {
    let curva: [PuntoCapital]
    let aperturas: Int
    let cierres: Int
    let posicionesAbiertas: Int
    let resultadoRealizado: Double
    let resultadoAbierto: Double
    let metricas: MetricasPaper
    let referencias: ReferenciasPaper
    let calibracion: CalibracionPaper
}

struct Evaluacion: Sendable {
    let jornadas: [JornadaBot]
    var senales: [Senal]
    let precision: Double
    let referencia: Double
    let rmse: Double
    let rmseCero: Double
    let rmseLineal: Double
    let rmseValidacion: Double
    let epoca: Int
    let aprendizaje: Aprendizaje
    let mseInicial: Double
    let perdidaValidacion: [Double]
    let neuronasAgregadas: Int
    let mae: Double
    let particiones: [String]
    let operaciones: Int
    let capitalFinal: Double
    let simulacionPaper: SimulacionPaper
    let curva: [PuntoCapital]
    let historial: [Operacion]
    let decisiones: Int
    let fecha: Date
    let congelable: EvaluacionCongeladaPaper
}

struct Aprendizaje: Codable, Sendable {
    let red: RedNeuronal
    let medias: [Double]
    let escalas: [Double]
    let ultimaValidacion: Int64
    let sesiones: Int
}

enum ErrorProyecto: LocalizedError {
    case datos(String)
    var errorDescription: String? {
        switch self { case .datos(let mensaje): mensaje }
    }
}

enum Modelo {
    static let dia: Int64 = 86_400_000
    static func inicioDiaUTC(_ fecha: Date = Date()) -> Date {
        Date(timeIntervalSince1970: floor(fecha.timeIntervalSince1970 / 86_400) * 86_400)
    }

    static let capitalInicial = 10_000.0
    static let fraccionPorOperacion = 1.0 / 40
    static let presupuestoPaper = capitalInicial * fraccionPorOperacion
    static let comisionTakerPaper = 0.001
    static let medioSpreadPaper = 0.0002
    static let deslizamientoPaper = 0.0005
    static let costoPorLado = comisionTakerPaper + medioSpreadPaper + deslizamientoPaper
    static let umbral = 0.004
    static let umbralPaperInicial = 0.003
    static let maxPosiciones = 10

    static func motivo(pronostico: Double, umbral: Double, elegida: Bool) -> String {
        if pronostico < umbral { return "Por debajo del umbral" }
        return elegida ? "Dentro del umbral y del cupo" : "Fuera del cupo de posiciones"
    }

    static func rasgos(_ velas: [Vela], indice i: Int) -> [Double] {
        let rezagos = ((i - 19)...i).map { velas[$0].cierre / velas[$0 - 1].cierre - 1 }
        let sma = velas[(i - 19)...i].reduce(0.0) { $0 + $1.cierre } / 20
        let media = rezagos.reduce(0, +) / 20
        let volatilidad = sqrt(rezagos.reduce(0.0) { $0 + pow($1 - media, 2) } / 19)
        return rezagos + [velas[i].cierre / sma - 1, volatilidad]
    }

    private struct Muestra {
        let par: String
        let fecha: Int64
        let rasgos: [Double]
        let retorno: Double?
        let retornoOperable: Double?
        let atr: Double?
    }

    static func evaluar(_ mercado: [String: [Vela]], umbral: Double = Modelo.umbral, maxPosiciones: Int = Modelo.maxPosiciones, memoria: Aprendizaje? = nil) throws -> Evaluacion {
        guard let serie = mercado.values.first, serie.count >= 100,
              let ultima = serie.last else {
            throw ErrorProyecto.datos("Se requiere al menos un par con 100 velas diarias comunes.")
        }
        let fechas = serie.map(\.inicio)
        guard zip(fechas, fechas.dropFirst()).allSatisfy({ $1 - $0 == dia }),
              mercado.values.allSatisfy({ $0.map(\.inicio) == fechas }) else {
            throw ErrorProyecto.datos("Los pares deben tener las mismas velas diarias consecutivas.")
        }
        let cantidad = fechas.count - 21
        let inicioVA = 21 + cantidad * 70 / 100
        let inicioTE = 21 + cantidad * 85 / 100
        let corte = fechas[inicioTE]
        func etiqueta(_ nombre: String, _ rango: Range<Int>) -> String {
            func diaUTC(_ i: Int) -> String {
                String(Date(timeIntervalSince1970: Double(fechas[i]) / 1000).ISO8601Format().prefix(10))
            }
            return "\(nombre) · \(diaUTC(rango.lowerBound)) a \(diaUTC(rango.upperBound - 1)) · \(rango.count * mercado.count) ejemplos"
        }
        let purga = 2
        let particiones = [etiqueta("TR", 21..<(inicioVA - purga)), etiqueta("VA", inicioVA..<(inicioTE - purga)),
                           etiqueta("TE", inicioTE..<fechas.count), "Separación de dos jornadas en los cortes"]
        let pares = mercado.keys.sorted()
        var entrenamiento: [Muestra] = []
        var validacion: [Muestra] = []
        var prueba: [Muestra] = []
        var ultimas: [(String, Double, Muestra)] = []
        for par in pares {
            guard let velas = mercado[par], let final = velas.last else { continue }
            for i in 20..<velas.count {
                let actual = velas[i]
                let siguiente = i + 1 < velas.count ? velas[i + 1] : nil
                let retorno = siguiente.map { $0.cierre / actual.cierre - 1 }
                let retornoOperable = siguiente.map { $0.cierre / $0.apertura - 1 }
                let muestra = Muestra(par: par, fecha: actual.inicio, rasgos: rasgos(velas, indice: i),
                                      retorno: retorno, retornoOperable: retornoOperable, atr: IndicadoresMercado.atr14(velas, hasta: i))
                if siguiente != nil {
                    if i + 1 < inicioVA - purga { entrenamiento.append(muestra) }
                    else if i >= inicioVA && i + 1 < inicioTE - purga { validacion.append(muestra) }
                    else if i >= inicioTE { prueba.append(muestra) }
                } else {
                    ultimas.append((par, final.cierre, muestra))
                }
            }
        }
        var medias = [Double](repeating: 0, count: 22)
        var escalas = [Double](repeating: 1, count: 22)
        var w = [Double](repeating: 0, count: 23)
        var claseBase = false

        func normalizar(_ muestra: Muestra) -> [Double] {
            [1] + (0..<22).map { j in min(8, max(-8, (muestra.rasgos[j] - medias[j]) / escalas[j])) }
        }

        func producto(_ x: [Double]) -> Double {
            zip(w, x).reduce(0.0) { $0 + $1.0 * $1.1 }
        }

        func entrenar() {
            let n = Double(entrenamiento.count)
            for j in 0..<22 {
                let media = entrenamiento.reduce(0.0) { $0 + $1.rasgos[j] } / n
                medias[j] = media
                let varianza = entrenamiento.reduce(0.0) { $0 + pow($1.rasgos[j] - media, 2) } / n
                escalas[j] = max(1e-8, sqrt(varianza))
            }
            let filas = entrenamiento.compactMap { m in m.retorno.map { (normalizar(m), $0) } }
            w = [Double](repeating: 0, count: 23)
            for _ in 0..<120 {
                var gradiente = [Double](repeating: 0, count: 23)
                for (x, y) in filas {
                    let error = producto(x) - y
                    for j in x.indices { gradiente[j] += error * x[j] }
                }
                for j in w.indices {
                    w[j] -= 0.025 * (gradiente[j] / n + (j == 0 ? 0 : 0.01 * w[j]))
                }
            }
            claseBase = Double(filas.filter { $0.1 >= umbral }.count) > n / 2
        }

        entrenar()
        let ultimaValidacion = fechas[inicioTE - 1]
        let anterior = memoria.flatMap { guardada -> Aprendizaje? in
            guard guardada.ultimaValidacion <= ultimaValidacion,
                  guardada.medias.count == 22, guardada.escalas.count == 22,
                  guardada.medias.allSatisfy({ $0.isFinite }),
                  guardada.escalas.allSatisfy({ $0 > 0 && $0.isFinite }),
                  guardada.red.valida(entradas: 23) else { return nil }
            return guardada
        }
        func entradaRed(_ muestra: Muestra) -> [Double] {
            guard let anterior else { return normalizar(muestra) }
            return [1] + (0..<22).map { j in
                min(8, max(-8, (muestra.rasgos[j] - anterior.medias[j]) / anterior.escalas[j]))
            }
        }
        func paresSupervisados(_ muestras: [Muestra]) -> [([Double], Double)] {
            muestras.compactMap { muestra in
                muestra.retorno.map { (entradaRed(muestra), $0) }
            }
        }
        let ajuste = try RedNeuronal.entrenar(tr: paresSupervisados(entrenamiento), va: paresSupervisados(validacion), inicial: anterior?.red)
        let aprendizaje = Aprendizaje(red: ajuste.red, medias: anterior?.medias ?? medias,
                                      escalas: anterior?.escalas ?? escalas,
                                      ultimaValidacion: ultimaValidacion, sesiones: (anterior?.sesiones ?? 0) + 1)
        func amplitudes(_ muestras: [Muestra]) -> [Int64: Double] {
            Dictionary(grouping: muestras, by: \.fecha).mapValues {
                CoordinadorPaper.amplitud($0.map { $0.rasgos[19] })
            }
        }
        let validacionAmplitud = amplitudes(validacion)
        let pruebaAmplitud = amplitudes(prueba)
        let amplitudActual = CoordinadorPaper.amplitud(ultimas.map { $0.2.rasgos[19] })
        func proyecciones(_ muestra: Muestra, amplitud: Double) -> [Double] {
            CoordinadorPaper.proyecciones(red: ajuste.red.pronosticar(entradaRed(muestra)),
                lineal: producto(normalizar(muestra)), distanciaSMA: muestra.rasgos[20], amplitud: amplitud)
        }
        let prediccionesVA = validacion.map { ($0, proyecciones($0, amplitud: validacionAmplitud[$0.fecha, default: 0])) }
        let coordinador = CoordinadorPaper(validacion: prediccionesVA.compactMap { muestra, predicciones in
            muestra.retornoOperable.map { (predicciones, $0) }
        }, umbral: umbral, costo: costoPorLado)
        let calibrador = CalibradorPaper(prediccionesVA.compactMap { muestra, predicciones in
            muestra.retorno.map { (coordinador.combinar(predicciones).retorno, $0 >= umbral) }
        })
        var observacionesProbabilidad: [(pronostico: Double, ocurre: Bool)] = []
        var capitalAzar = capitalInicial
        var capitalSMA = capitalInicial
        var estadoAzar: UInt64 = 1729
        let factorCostos = (1 - costoPorLado) / (1 + costoPorLado)
        func rendimientoDiario(_ retornos: [Double]) -> Double {
            retornos.reduce(0) { $0 + ((1 + $1) * factorCostos - 1) * fraccionPorOperacion }
        }
        var erroresLineal = 0.0
        var erroresAbsolutos = 0.0
        var erroresCuadrados = 0.0
        var erroresCero = 0.0
        var aciertos = 0
        var aciertosBase = 0
        var operaciones = 0
        var resultados: [Int64: Double] = [:]
        var historial: [Operacion] = []
        var jornadas: [JornadaBot] = []
        var patrimonio = capitalInicial
        var carteraPaper = Cartera()
        var aperturasPaper = 0
        var curvaPaper = [PuntoCapital(fecha: Date(timeIntervalSince1970: Double(corte) / 1000), saldo: capitalInicial)]
        let porFecha = mercado.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.inicio, $0) }) }
        let dias = Dictionary(grouping: prueba, by: \.fecha)
        for fecha in dias.keys.sorted() {
            let muestras = dias[fecha, default: []]
            let atrPorPar = Dictionary(uniqueKeysWithValues: muestras.compactMap { muestra in
                muestra.atr.map { (muestra.par, $0) }
            })
            var ranking: [(pronostico: Double, retorno: Double, operable: Double, par: String, red: Double)] = []
            for muestra in muestras {
                guard let retorno = muestra.retorno, let operable = muestra.retornoOperable else { continue }
                let entrada = normalizar(muestra)
                erroresLineal += pow(producto(entrada) - retorno, 2)
                let predicciones = proyecciones(muestra, amplitud: pruebaAmplitud[muestra.fecha, default: 0])
                let mezcla = coordinador.combinar(predicciones)
                ranking.append((mezcla.retorno, retorno, operable, muestra.par, predicciones[0]))
            }
            ranking.sort {
                if $0.pronostico == $1.pronostico { return $0.par < $1.par }
                return $0.pronostico > $1.pronostico
            }
            for (p, retorno, _, _, red) in ranking {
                erroresAbsolutos += abs(red - retorno)
                erroresCuadrados += pow(red - retorno, 2)
                erroresCero += pow(retorno, 2)
                observacionesProbabilidad.append((p, retorno >= umbral))
                if (p >= umbral) == (retorno >= umbral) { aciertos += 1 }
                if claseBase == (retorno >= umbral) { aciertosBase += 1 }
            }
            let jornadaPaper = Date(timeIntervalSince1970: Double(fecha + dia) / 1000)
            var aperturasPorPar: [String: Double] = [:]
            var cierresPorPar: [String: Double] = [:]
            var senalesPaper: [Senal] = []
            for fila in ranking {
                guard let previa = porFecha[fila.par]?[fecha], let vela = porFecha[fila.par]?[fecha + dia] else { continue }
                aperturasPorPar[fila.par] = vela.apertura
                cierresPorPar[fila.par] = vela.cierre
                senalesPaper.append(Senal(par: fila.par, precio: previa.cierre, pronostico: fila.pronostico, atr: atrPorPar[fila.par]))
            }
            let cicloPaper = try carteraPaper.ejecutarBot(jornada: jornadaPaper, senales: senalesPaper,
                                                            precios: aperturasPorPar, umbral: umbral, limite: maxPosiciones, fechaEjecucion: jornadaPaper)
            aperturasPaper += cicloPaper.aperturas
            let valorPaper = carteraPaper.posiciones.reduce(carteraPaper.saldo) { valor, posicion in
                valor + posicion.liquidacion(a: cierresPorPar[posicion.par] ?? posicion.entrada)
            }
            curvaPaper.append(PuntoCapital(fecha: jornadaPaper.addingTimeInterval(86_400), saldo: valorPaper))
            let compras = ranking.filter { $0.pronostico >= umbral }.prefix(maxPosiciones)
            operaciones += compras.count
            let escogidasAlAzar = ranking.sorted { $0.par < $1.par }.map { fila in
                estadoAzar = 2862933555777941757 &* estadoAzar &+ 3037000493
                return (estadoAzar, fila.operable)
            }.sorted { $0.0 < $1.0 }.prefix(compras.count).map { $0.1 }
            capitalAzar *= 1 + rendimientoDiario(escogidasAlAzar)
            let elegiblesSMA = muestras.filter { $0.rasgos[20] > 0 }
                .sorted { $0.rasgos[20] == $1.rasgos[20] ? $0.par < $1.par : $0.rasgos[20] > $1.rasgos[20] }
                .prefix(maxPosiciones).compactMap(\.retornoOperable)
            capitalSMA *= 1 + rendimientoDiario(elegiblesSMA)
            var rendimientoDiario = 0.0
            for compra in compras {
                let neto = (1 + compra.operable) * (1 - costoPorLado) / (1 + costoPorLado) - 1
                historial.append(Operacion(fecha: fecha + dia, par: compra.par, pronostico: compra.pronostico, neto: neto))
                rendimientoDiario += neto * fraccionPorOperacion
            }
            resultados[fecha] = rendimientoDiario
            patrimonio *= 1 + rendimientoDiario
            let elegidas = Set(compras.map(\.par))
            let decisiones = ranking.compactMap { fila -> DecisionBot? in
                guard let actual = porFecha[fila.par]?[fecha] else { return nil }
                let ejecutada = elegidas.contains(fila.par) ? porFecha[fila.par]?[fecha + dia] : nil
                let neto = ejecutada.map { $0.cierre / $0.apertura * (1 - costoPorLado) / (1 + costoPorLado) - 1 }
                return DecisionBot(par: fila.par, precio: actual.cierre, pronostico: fila.pronostico,
                                   motivo: motivo(pronostico: fila.pronostico, umbral: umbral, elegida: ejecutada != nil),
                                   apertura: ejecutada?.apertura, cierre: ejecutada?.cierre, neto: neto)
            }
            jornadas.append(JornadaBot(fecha: Date(timeIntervalSince1970: Double(fecha + dia) / 1000),
                                        decisiones: decisiones, patrimonio: patrimonio, umbral: umbral, cupo: maxPosiciones))
        }
        var capital = capitalInicial
        var curva = [PuntoCapital(fecha: Date(timeIntervalSince1970: Double(corte) / 1000), saldo: capital)]
        for diaSenal in resultados.keys.sorted() {
            capital *= 1 + resultados[diaSenal, default: 0]
            curva.append(PuntoCapital(fecha: Date(timeIntervalSince1970: Double(diaSenal + 2 * dia) / 1000), saldo: capital))
        }
        var senales: [Senal] = []
        for (par, precio, muestra) in ultimas {
            let mezcla = coordinador.combinar(proyecciones(muestra, amplitud: amplitudActual))
            senales.append(Senal(par: par, precio: precio, pronostico: mezcla.retorno,
                                 probabilidadUmbral: calibrador.predecir(mezcla.retorno), votos: mezcla.votos, atr: muestra.atr))
        }
        senales.sort {
            if $0.pronostico == $1.pronostico { return $0.par < $1.par }
            return $0.pronostico > $1.pronostico
        }
        let ultimaJornada = dias.keys.max() ?? corte
        let primeraJornada = dias.keys.min() ?? corte
        let mantener = pares.compactMap { par -> Double? in
            guard let inicial = porFecha[par]?[primeraJornada + dia],
                  let final = porFecha[par]?[ultimaJornada + dia] else { return nil }
            return final.cierre / inicial.apertura * factorCostos - 1
        }
        let referencias = ReferenciasPaper(modelo: capital / capitalInicial - 1,
            mantener: mantener.reduce(0, +) / Double(max(1, mantener.count)),
            azar: capitalAzar / capitalInicial - 1, sma20: capitalSMA / capitalInicial - 1)
        let realizadoPaper = carteraPaper.cerradas.reduce(0.0) { $0 + $1.ganancia }
        let simulacionPaper = SimulacionPaper(curva: curvaPaper, aperturas: aperturasPaper,
                                              cierres: carteraPaper.cerradas.count,
                                              posicionesAbiertas: carteraPaper.posiciones.count,
                                              resultadoRealizado: realizadoPaper,
                                              resultadoAbierto: (curvaPaper.last?.saldo ?? capitalInicial) - capitalInicial - realizadoPaper,
                                              metricas: MetricasPaper(cierres: carteraPaper.cerradas.map(\.ganancia), curva: curvaPaper),
                                              referencias: referencias,
                                              calibracion: calibrador.evaluar(observacionesProbabilidad))
        return Evaluacion(jornadas: jornadas, senales: senales, precision: Double(aciertos) / Double(prueba.count),
                          referencia: Double(aciertosBase) / Double(prueba.count),
                          rmse: sqrt(erroresCuadrados / Double(prueba.count)),
                          rmseCero: sqrt(erroresCero / Double(prueba.count)),
                          rmseLineal: sqrt(erroresLineal / Double(prueba.count)),
                          rmseValidacion: ajuste.rmse, epoca: ajuste.epoca, aprendizaje: aprendizaje, mseInicial: ajuste.mseInicial,
                          perdidaValidacion: ajuste.perdida, neuronasAgregadas: ajuste.red.neuronas - (anterior?.red.neuronas ?? RedNeuronal.neuronasIniciales),
                          mae: erroresAbsolutos / Double(prueba.count), particiones: particiones, operaciones: operaciones,
                          capitalFinal: capital, simulacionPaper: simulacionPaper, curva: curva, historial: historial.reversed(), decisiones: prueba.count + senales.count,
                          fecha: Date(timeIntervalSince1970: Double(ultima.inicio + dia) / 1000),
                          congelable: EvaluacionCongeladaPaper(calibrador: calibrador, coordinador: coordinador,
                            aprendizaje: aprendizaje, mediasLineales: medias, escalasLineales: escalas,
                            pesosLineales: w, umbral: umbral, cupo: maxPosiciones,
                            universo: pares, ultimaVela: ultima.inicio))
    }
}

/// Regresión con una capa Swish y salida lineal.
struct RedNeuronal: Codable, Sendable {
    static let neuronasIniciales = 12
    static let neuronasMaximas = 24
    static let escalaObjetivo = 100.0
    private let entradas: Int
    private var parametros: [Double]

    // El ancho se deduce del formato existente para conservar las memorias guardadas.
    var neuronas: Int { (parametros.count - 1) / (entradas + 1) }

    private struct Generador: RandomNumberGenerator {
        var estado: UInt64

        mutating func next() -> UInt64 {
            estado &+= 0x9E3779B97F4A7C15
            var valor = estado
            valor = (valor ^ (valor >> 30)) &* 0xBF58476D1CE4E5B9
            valor = (valor ^ (valor >> 27)) &* 0x94D049BB133111EB
            return valor ^ (valor >> 31)
        }

        mutating func peso(amplitud: Double) -> Double {
            (Double(next() >> 11) / 9_007_199_254_740_992 * 2 - 1) * amplitud
        }
    }

    func pesoSalida(neurona: Int) -> Double {
        parametros[neuronas * entradas + neurona]
    }

    init(entradas: Int) {
        self.entradas = entradas
        var azar = Generador(estado: 42)
        let amplitud = sqrt(6 / Double(entradas + Self.neuronasIniciales))
        parametros = (0..<(Self.neuronasIniciales * entradas)).map { _ in
            azar.peso(amplitud: amplitud)
        }
        parametros += (0..<Self.neuronasIniciales).map { _ in azar.peso(amplitud: 0.1) }
        parametros.append(0)
    }

    func valida(entradas: Int) -> Bool {
        self.entradas == entradas && (Self.neuronasIniciales...Self.neuronasMaximas).contains(neuronas)
            && parametros.count == neuronas * (entradas + 1) + 1
            && parametros.allSatisfy { $0.isFinite }
    }

    private func ampliada() -> Self {
        var candidata = self
        let nuevas = min(2, Self.neuronasMaximas - neuronas)
        let inicioSalida = neuronas * entradas
        let amplitud = sqrt(6 / Double(entradas + neuronas + nuevas))
        var azar = Generador(estado: UInt64(neuronas))
        let pesos = (0..<(nuevas * entradas)).map { _ in azar.peso(amplitud: amplitud) }
        candidata.parametros.insert(contentsOf: pesos, at: inicioSalida)
        // Una salida inicial de cero conserva los pronósticos al ampliar la red.
        candidata.parametros.insert(contentsOf: Array(repeating: 0.0, count: nuevas),
                                    at: candidata.parametros.count - 1)
        return candidata
    }

    private func activar(_ x: [Double], ocultas: inout [Double], derivadas: inout [Double]) -> Double {
        let salida = neuronas * entradas
        var valor = parametros[salida + neuronas]
        for h in 0..<neuronas {
            let inicio = h * entradas
            var suma = 0.0
            for j in 0..<entradas { suma += parametros[inicio + j] * x[j] }
            let sigmoide = 1 / (1 + exp(-suma))
            ocultas[h] = suma * sigmoide
            derivadas[h] = sigmoide + ocultas[h] * (1 - sigmoide)
            valor += parametros[salida + h] * ocultas[h]
        }
        return valor
    }

    struct Lectura {
        let entradas: [Double]
        let activaciones: [Double]
        let pesosEntrada: [Double]
        let pesosSalida: [Double]
        let pronostico: Double
    }

    func lectura(_ x: [Double]) -> Lectura? {
        guard x.count == entradas else { return nil }
        var ocultas = [Double](repeating: 0, count: neuronas)
        var derivadas = ocultas
        let valor = activar(x, ocultas: &ocultas, derivadas: &derivadas)
        return Lectura(entradas: x, activaciones: ocultas,
                       pesosEntrada: Array(parametros.prefix(neuronas * entradas)),
                       pesosSalida: (0..<neuronas).map { pesoSalida(neurona: $0) },
                       pronostico: valor / Self.escalaObjetivo)
    }

    func pronosticar(_ x: [Double]) -> Double {
        var ocultas = [Double](repeating: 0, count: neuronas)
        var derivadas = ocultas
        return activar(x, ocultas: &ocultas, derivadas: &derivadas) / Self.escalaObjetivo
    }

    mutating func aprenderLote(_ ejemplos: [([Double], Double)]) {
        guard !ejemplos.isEmpty else { return }
        var gradiente = [Double](repeating: 0, count: parametros.count)
        var ocultas = [Double](repeating: 0, count: neuronas)
        var derivadas = ocultas
        let salida = neuronas * entradas
        let sesgo = salida + neuronas
        for (x, objetivo) in ejemplos {
            let residuo = activar(x, ocultas: &ocultas, derivadas: &derivadas) - objetivo * Self.escalaObjetivo
            let error = min(4, max(-4, residuo))
            gradiente[sesgo] += error
            for h in 0..<neuronas {
                gradiente[salida + h] += error * ocultas[h]
                let delta = error * parametros[salida + h] * derivadas[h]
                for j in 0..<entradas { gradiente[h * entradas + j] += delta * x[j] }
            }
        }
        let tasa = 0.001 / Double(ejemplos.count)
        for j in parametros.indices { parametros[j] -= tasa * gradiente[j] }
    }

    static func entrenar(tr: [([Double], Double)], va: [([Double], Double)], inicial: Self?) throws
        -> (red: Self, epoca: Int, rmse: Double, mseInicial: Double, perdida: [Double]) {
        let partida = inicial ?? Self(entradas: tr[0].0.count)
        func mse(_ modelo: Self) -> Double {
            va.reduce(0.0) { $0 + pow(modelo.pronosticar($1.0) - $1.1, 2) } / Double(va.count)
        }
        let mseInicial = mse(partida)
        let epocasBase = inicial == nil ? 32 : 12
        let base = try ajustar(partida, tr: tr, epocas: epocasBase, mse: mse)
        if base.red.neuronas < neuronasMaximas {
            let candidata = try ajustar(base.red.ampliada(), tr: tr, epocas: 16, mse: mse)
            let historial = Array(base.perdida.prefix(base.epoca + 1))
            // La mejora mínima evita crecer por diferencias de redondeo.
            let control = try ajustar(base.red, tr: tr, epocas: 16, mse: mse)
            if candidata.error < control.error * 0.999 {
                return (candidata.red, base.epoca + candidata.epoca, sqrt(candidata.error),
                        mseInicial, historial + Array(candidata.perdida.dropFirst()))
            }
            let epoca = base.epoca + control.epoca
            return (control.red, epoca, sqrt(control.error), mseInicial, historial + Array(control.perdida.dropFirst()))
        }
        return (base.red, base.epoca, sqrt(base.error), mseInicial, base.perdida)
    }

    private static func ajustar(_ partida: Self, tr: [([Double], Double)], epocas: Int,
                                mse: (Self) -> Double) throws
        -> (red: Self, epoca: Int, error: Double, perdida: [Double]) {
        var red = partida
        var mejor = partida
        var mejorError = mse(partida)
        var mejorEpoca = 0
        var perdida = [mejorError]
        let neuronas = red.neuronas
        var orden = Array(tr.indices)
        var azar = Generador(estado: 142)
        var estancadas = 0
        var tasa = 0.001
        var beta1Potencia = 1.0
        var beta2Potencia = 1.0
        var primerMomento = [Double](repeating: 0, count: red.parametros.count)
        var segundoMomento = primerMomento
        var ocultas = [Double](repeating: 0, count: neuronas)
        var derivadas = ocultas
        let lote = 64
        let salida = neuronas * red.entradas
        let sesgo = salida + neuronas
        for epoca in 1...epocas {
            try Task.checkCancellation()
            orden.shuffle(using: &azar)
            for inicio in stride(from: 0, to: tr.count, by: lote) {
                let fin = min(inicio + lote, tr.count)
                var gradiente = [Double](repeating: 0, count: red.parametros.count)
                for indice in orden[inicio..<fin] {
                    let (x, y) = tr[indice]
                    let error = red.activar(x, ocultas: &ocultas, derivadas: &derivadas) - y * escalaObjetivo
                    gradiente[sesgo] += error
                    for h in 0..<neuronas {
                        gradiente[salida + h] += error * ocultas[h]
                        let delta = error * red.parametros[salida + h] * derivadas[h]
                        for j in 0..<red.entradas { gradiente[h * red.entradas + j] += delta * x[j] }
                    }
                }
                beta1Potencia *= 0.9
                beta2Potencia *= 0.999
                for j in gradiente.indices {
                    let esPeso = j < sesgo && (j >= salida || j % red.entradas != 0)
                    let l2 = esPeso ? 0.0001 * red.parametros[j] : 0
                    let g = 2 * (gradiente[j] / Double(fin - inicio) + l2)
                    primerMomento[j] = 0.9 * primerMomento[j] + 0.1 * g
                    segundoMomento[j] = 0.999 * segundoMomento[j] + 0.001 * g * g
                    let m = primerMomento[j] / (1 - beta1Potencia)
                    let v = segundoMomento[j] / (1 - beta2Potencia)
                    red.parametros[j] -= tasa * m / (sqrt(v) + 1e-8)
                }
            }
            let error = mse(red)
            guard error.isFinite else { throw ErrorProyecto.datos("El entrenamiento neuronal produjo un error no finito.") }
            perdida.append(error)
            if error < mejorError {
                mejorError = error
                mejorEpoca = epoca
                mejor = red
                estancadas = 0
            } else {
                estancadas += 1
                if estancadas.isMultiple(of: 3) { tasa *= 0.5 }
                if estancadas >= 9 { break }
            }
        }
        return (mejor, mejorEpoca, mejorError, perdida)
    }
}
