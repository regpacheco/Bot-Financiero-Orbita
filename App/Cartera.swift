import Foundation

struct Cartera: Codable {
    struct Plan: Codable {
        static let stop = 0.02
        static let objetivo = 0.04
        static let diasMaximos = 5.0
        let stopLoss: Double
        let takeProfit: Double
        let vence: Date
        let riesgoNeto: Double

        init(entrada: Double, presupuesto: Double, fecha: Date, atr: Double? = nil) {
            let distancia = Self.distancia(entrada: entrada, atr: atr)
            stopLoss = entrada * (1 - distancia)
            takeProfit = entrada * (1 + (atr == nil ? Self.objetivo : distancia * 2.5))
            vence = fecha.addingTimeInterval(Self.diasMaximos * 86_400)
            riesgoNeto = presupuesto * Self.perdida(distancia)
        }

        static func distancia(entrada: Double, atr: Double?) -> Double {
            guard let atr, atr.isFinite, atr > 0, entrada > 0 else { return stop }
            return min(0.04, max(0.01, 1.5 * atr / entrada))
        }

        static var perdidaFraccional: Double { perdida(stop) }

        static func perdida(_ distancia: Double) -> Double {
            1 - (1 - distancia) * (1 - Modelo.costoPorLado) / (1 + Modelo.costoPorLado)
        }

        static var recompensaFraccional: Double {
            (1 + objetivo) * (1 - Modelo.costoPorLado) / (1 + Modelo.costoPorLado) - 1
        }
    }

    struct Control: Codable {
        let jornada: Date
        let apertura: Double
        var maximo: Double
    }

    var control: Control?
    var bloqueo: String?
    var cierresAlRearmar: Int?

    struct Posicion: Identifiable, Codable {
        var id: String { par }
        let par: String
        let unidades: Double
        let entrada: Double
        let costo: Double
        let fecha: Date
        var jornadaBot: Date? = nil
        var planGuardado: Plan? = nil
        var plan: Plan { planGuardado ?? Plan(entrada: entrada, presupuesto: costo, fecha: fecha) }

        func liquidacion(a precio: Double) -> Double {
            unidades * precio * (1 - Modelo.costoPorLado)
        }
    }

    struct Cierre: Identifiable, Codable {
        let id = UUID()
        let par: String
        let fecha: Date
        let ganancia: Double

        var posicion: Posicion? = nil
        var precioSalida: Double? = nil
        var motivo: String? = nil

        enum CodingKeys: String, CodingKey { case par, fecha, ganancia, posicion, precioSalida, motivo }
    }

    var saldo = Modelo.capitalInicial
    var posiciones: [Posicion] = []
    var cerradas: [Cierre] = []
    var ultimaJornadaBot: Date?

    @discardableResult
    mutating func ejecutarBot(jornada: Date, senales: [Senal], precios: [String: Double],
                               umbral: Double, limite: Int, fechaEjecucion: Date = .now) throws -> (aperturas: Int, cierres: Int, cambio: Bool) {
        if let ultimaJornadaBot, ultimaJornadaBot > jornada { return (0, 0, false) }
        var siguiente = self
        var aperturas = 0
        var cierres = 0
        var abiertas = Set(posiciones.map(\.par))
        var compradasHoy = Set(posiciones.filter { $0.jornadaBot == jornada }.map(\.par))
        if ultimaJornadaBot == jornada {
            compradasHoy.formUnion(cerradas.compactMap { cierre in
                cierre.posicion?.jornadaBot == jornada ? cierre.par : nil
            })
        }

        for posicion in posiciones {
            guard let precio = precios[posicion.par], precio.isFinite, precio > 0 else { continue }
            let plan = posicion.plan
            let motivo: String
            if precio <= plan.stopLoss { motivo = "Stop loss PAPER" }
            else if precio >= plan.takeProfit { motivo = "Take profit PAPER" }
            else if fechaEjecucion >= plan.vence { motivo = "Tiempo máximo PAPER" }
            else { continue }
            try siguiente.vender(posicion.par, precio: precio, motivo: motivo, fecha: fechaEjecucion)
            abiertas.remove(posicion.par)
            if posicion.jornadaBot == jornada { compradasHoy.insert(posicion.par) }
            cierres += 1
        }
        let preciosCompletos = siguiente.posiciones.allSatisfy { posicion in
            guard let precio = precios[posicion.par] else { return false }
            return precio.isFinite && precio > 0
        }
        let cambioRiesgo = siguiente.actualizarRiesgo(jornada: jornada, precios: precios)

        let pronosticos = Dictionary(senales.map { ($0.par, $0.pronostico) }, uniquingKeysWith: max)
        let reemplazables = posiciones.filter { posicion in
            guard let apertura = posicion.jornadaBot, apertura < jornada,
                  let pronostico = pronosticos[posicion.par] else { return false }
            return pronostico < umbral
        }.sorted { izquierda, derecha in
            let primero = pronosticos[izquierda.par, default: 0]
            let segundo = pronosticos[derecha.par, default: 0]
            return primero == segundo ? izquierda.par < derecha.par : primero < segundo
        }

        for senal in senales where senal.pronostico >= umbral {
            guard preciosCompletos, siguiente.bloqueo == nil else { break }
            guard compradasHoy.count < limite, siguiente.posiciones.count <= limite else { break }
            guard !abiertas.contains(senal.par), !compradasHoy.contains(senal.par),
                  let precio = precios[senal.par], precio.isFinite, precio > 0 else { continue }
            let presupuesto = siguiente.presupuestoLimitado(Modelo.presupuestoPaper, precio: precio, atr: senal.atr)
            guard presupuesto > 0 else { continue }
            if siguiente.posiciones.count == limite || siguiente.saldo < presupuesto {
                guard let reemplazo = reemplazables.first(where: { posicion in
                    guard abiertas.contains(posicion.par), let salida = precios[posicion.par],
                          salida.isFinite, salida > 0 else { return false }
                    return siguiente.saldo + posicion.liquidacion(a: salida) >= presupuesto
                }), let salida = precios[reemplazo.par] else { continue }
                try siguiente.vender(reemplazo.par, precio: salida,
                                      motivo: "Señal por debajo del umbral. Reemplazo: \(senal.par).", fecha: fechaEjecucion)
                abiertas.remove(reemplazo.par)
                cierres += 1
                _ = siguiente.actualizarRiesgo(jornada: jornada, precios: precios)
                guard siguiente.bloqueo == nil else { break }
            }
            try siguiente.comprar(senal.par, precio: precio, presupuesto: presupuesto, limite: limite, jornadaBot: jornada, fecha: fechaEjecucion, atr: senal.atr)
            abiertas.insert(senal.par)
            compradasHoy.insert(senal.par)
            aperturas += 1
        }
        let cambio = ultimaJornadaBot != jornada || aperturas > 0 || cierres > 0 || cambioRiesgo
        if cambio {
            siguiente.ultimaJornadaBot = jornada
            self = siguiente
        }
        return (aperturas, cierres, cambio)
    }

    private func presupuestoLimitado(_ solicitado: Double, precio: Double, atr: Double?) -> Double {
        let base = saldo + posiciones.reduce(0.0) { $0 + $1.costo }
        let riesgo = Plan.perdida(Plan.distancia(entrada: precio, atr: atr))
        let cerradasValidas = cerradas.prefix(100).compactMap { cierre -> Double? in
            guard let costo = cierre.posicion?.costo, costo > 0 else { return nil }
            return cierre.ganancia / costo
        }
        let fraccion = Self.fraccionKelly(cerradasValidas) ?? 0.005 / riesgo
        return min(solicitado, Modelo.presupuestoPaper, base * fraccion, base * 0.005 / riesgo)
    }

    static func fraccionKelly(_ retornos: [Double]) -> Double? {
        guard retornos.count >= 30 else { return nil }
        let ganancias = retornos.filter { $0 > 0 }
        let perdidas = retornos.filter { $0 < 0 }
        guard !ganancias.isEmpty, !perdidas.isEmpty,
              let inferior = MetricasPaper(cierres: retornos, curva: []).wilson?.lowerBound else { return 0 }
        let gananciaMedia = ganancias.reduce(0, +) / Double(ganancias.count)
        let perdidaMedia = -perdidas.reduce(0, +) / Double(perdidas.count)
        return 0.5 * max(0, inferior - (1 - inferior) / (gananciaMedia / perdidaMedia))
    }

    @discardableResult
    mutating func actualizarRiesgo(jornada: Date, precios: [String: Double]) -> Bool {
        guard posiciones.allSatisfy({ posicion in
            guard let precio = precios[posicion.par] else { return false }
            return precio.isFinite && precio > 0
        }) else { return false }
        let anterior = bloqueo
        let patrimonio = posiciones.reduce(saldo) { $0 + $1.liquidacion(a: precios[$1.par]!) }
        let controlAnterior = control
        if control?.jornada != jornada {
            control = Control(jornada: jornada, apertura: patrimonio, maximo: patrimonio)
        } else if let maximo = control?.maximo, patrimonio > maximo {
            control?.maximo = patrimonio
        }
        if bloqueo == nil, let control {
            if patrimonio < control.apertura * 0.98 { bloqueo = "Pérdida diaria PAPER de 2%" }
            else if patrimonio < control.maximo * 0.97 { bloqueo = "Caída intradía PAPER de 3%" }
            else if cerradas.count - (cierresAlRearmar ?? 0) >= 4,
                    cerradas.prefix(4).allSatisfy({ $0.ganancia < 0 }) {
                bloqueo = "Cuatro cierres PAPER con pérdida consecutiva"
            }
        }
        return controlAnterior?.jornada != control?.jornada
            || controlAnterior?.maximo != control?.maximo || anterior != bloqueo
    }

    mutating func rearmarRiesgo() {
        bloqueo = nil
        control = nil
        cierresAlRearmar = cerradas.count
    }

    mutating func comprar(_ par: String, precio: Double, presupuesto: Double, limite: Int, jornadaBot: Date? = nil, fecha: Date = .now, atr: Double? = nil) throws {
        guard bloqueo == nil else { throw ErrorProyecto.datos("Entradas PAPER bloqueadas. Rearma el riesgo antes de comprar.") }
        let presupuesto = presupuestoLimitado(presupuesto, precio: precio, atr: atr)
        guard !posiciones.contains(where: { $0.par == par }), posiciones.count < limite else {
            throw ErrorProyecto.datos("Ese activo ya está abierto o alcanzaste el límite de posiciones.")
        }
        guard presupuesto.isFinite, presupuesto > 0, presupuesto <= saldo,
              precio.isFinite, precio > 0 else {
            throw ErrorProyecto.datos("No hay cotización válida o saldo virtual suficiente.")
        }
        let unidades = presupuesto / (precio * (1 + Modelo.costoPorLado))
        saldo -= presupuesto
        posiciones.append(Posicion(par: par, unidades: unidades, entrada: precio, costo: presupuesto, fecha: fecha, jornadaBot: jornadaBot,
                                   planGuardado: Plan(entrada: precio, presupuesto: presupuesto, fecha: fecha, atr: atr)))
    }

    mutating func vender(_ par: String, precio: Double, motivo: String = "Cierre manual", fecha: Date = .now) throws {
        guard let indice = posiciones.firstIndex(where: { $0.par == par }),
              precio.isFinite, precio > 0 else {
            throw ErrorProyecto.datos("No hay una posición con cotización válida para cerrar.")
        }
        let posicion = posiciones.remove(at: indice)
        let ingreso = posicion.liquidacion(a: precio)
        saldo += ingreso
        cerradas.insert(Cierre(par: par, fecha: fecha, ganancia: ingreso - posicion.costo, posicion: posicion, precioSalida: precio, motivo: motivo), at: 0)
    }
}
