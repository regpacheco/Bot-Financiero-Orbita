import Charts
import SwiftUI

enum IndicadorGrafica: String, CaseIterable, Identifiable {
    case ac = "Oscilador acelerador", ad = "Acumulación/Distribución", alligator = "Aligátor"
    case adx = "Índice medio de movimiento direccional", atr = "Rango verdadero medio"
    case ao = "Oscilador impresionante", bears = "Bears Power", bandas = "Bollinger Bands"
    case bulls = "Bulls Power", cci = "Índice de Canales de Productos Básicos"
    case dem = "DeMarker", sobres = "Sobres"
    var id: Self { self }

    struct Punto: Identifiable {
        let fecha: Date
        let serie: String
        let valor: Double
        var id: String { "\(fecha.timeIntervalSince1970):\(serie)" }
    }

    func calcular(_ velas: [Vela], dias: Int) -> [Punto] {
        guard !velas.isEmpty else { return [] }
        let cierres = velas.map(\.cierre)
        let altos = velas.map { $0.maximo ?? max($0.apertura, $0.cierre) }
        let bajos = velas.map { $0.minimo ?? min($0.apertura, $0.cierre) }
        let medianas = zip(altos, bajos).map { ($0 + $1) / 2 }
        let tipicos = cierres.indices.map { (altos[$0] + bajos[$0] + cierres[$0]) / 3 }
        let serie: [(String, [Double?], Int)]

        switch self {
        case .ac, .ao:
            let ao = zip(Self.sma(medianas, 5), Self.sma(medianas, 34)).map { corto, largo in
                corto.flatMap { a in largo.map { a - $0 } }
            }
            if self == .ao {
                serie = [("AO 5/34", ao, 0)]
            } else {
                let media = Self.ventana(ao, 5) { $0.reduce(0, +) / 5 }
                let ac = zip(ao, media).map { valor, promedio in valor.flatMap { a in promedio.map { a - $0 } } }
                serie = [("AC 5/34/5", ac, 0)]
            }
        case .ad:
            var total = 0.0
            let acumulado = cierres.indices.map { i -> Double? in
                let rango = altos[i] - bajos[i]
                if rango > 0 { total += (2 * cierres[i] - altos[i] - bajos[i]) / rango * velas[i].volumen }
                return total
            }
            serie = [("A/D", acumulado, 0)]
        case .alligator:
            serie = [("Mandíbula 13+8", Self.suavizar(medianas.map(Optional.some), 13), 8),
                     ("Dientes 8+5", Self.suavizar(medianas.map(Optional.some), 8), 5),
                     ("Labios 5+3", Self.suavizar(medianas.map(Optional.some), 5), 3)]
        case .atr, .adx:
            var tr: [Double?] = [nil]
            var dmMas: [Double?] = [nil]
            var dmMenos: [Double?] = [nil]
            for i in cierres.indices.dropFirst() {
                tr.append(max(altos[i] - bajos[i], abs(altos[i] - cierres[i-1]), abs(bajos[i] - cierres[i-1])))
                let arriba = altos[i] - altos[i-1]
                let abajo = bajos[i-1] - bajos[i]
                dmMas.append(arriba > abajo ? max(0, arriba) : 0)
                dmMenos.append(abajo > arriba ? max(0, abajo) : 0)
            }
            let atr = Self.suavizar(tr, 14)
            if self == .atr {
                serie = [("ATR 14 · Wilder", atr, 0)]
            } else {
                func di(_ dm: [Double?]) -> [Double?] {
                    zip(Self.suavizar(dm, 14), atr).map { mov, rango in
                        mov.flatMap { m in rango.map { $0 > 0 ? 100 * m / $0 : 0 } }
                    }
                }
                let mas = di(dmMas), menos = di(dmMenos)
                let dx = zip(mas, menos).map { mas, menos in
                    mas.flatMap { a in menos.map { b in a + b > 0 ? 100 * abs(a - b) / (a + b) : 0 } }
                }
                serie = [("ADX 14 · Wilder", Self.suavizar(dx, 14), 0), ("+DI", mas, 0), ("−DI", menos, 0)]
            }
        case .bears, .bulls:
            let valores = self == .bears ? bajos : altos
            let ema = Self.suavizar(cierres.map(Optional.some), 13, alfa: 2.0 / 14)
            serie = [("EMA 13", zip(valores, ema).map { precio, media in media.map { precio - $0 } }, 0)]
        case .bandas:
            let media = Self.sma(cierres, 20)
            let desviacion = Self.ventana(cierres.map(Optional.some), 20) { datos in
                let promedio = datos.reduce(0, +) / 20
                return sqrt(datos.reduce(0.0) { $0 + pow($1 - promedio, 2) } / 20)
            }
            let superior = zip(media, desviacion).map { m, d in m.flatMap { a in d.map { a + 2 * $0 } } }
            let inferior = zip(media, desviacion).map { m, d in m.flatMap { a in d.map { a - 2 * $0 } } }
            serie = [("Superior", superior, 0), ("SMA 20", media, 0), ("Inferior", inferior, 0)]
        case .cci:
            let cci = Self.ventana(tipicos.map(Optional.some), 20) { datos in
                let media = datos.reduce(0, +) / 20
                let desvio = datos.reduce(0.0) { $0 + abs($1 - media) } / 20
                return desvio > 0 ? ((datos.last ?? media) - media) / (0.015 * desvio) : 0
            }
            serie = [("CCI 20", cci, 0)]
        case .dem:
            let maximos: [Double?] = [nil] + altos.indices.dropFirst().map { max(0, altos[$0] - altos[$0-1]) }
            let minimos: [Double?] = [nil] + bajos.indices.dropFirst().map { max(0, bajos[$0-1] - bajos[$0]) }
            let dem = zip(Self.ventana(maximos, 14) { $0.reduce(0, +) },
                          Self.ventana(minimos, 14) { $0.reduce(0, +) }).map { maximo, minimo in
                maximo.flatMap { a in minimo.map { b in a + b > 0 ? a / (a + b) : 0.5 } }
            }
            serie = [("DeMarker 14", dem, 0)]
        case .sobres:
            let media = Self.sma(cierres, 20)
            serie = [("SMA 20 + 0.5%", media.map { $0.map { $0 * 1.005 } }, 0),
                     ("SMA 20 − 0.5%", media.map { $0.map { $0 * 0.995 } }, 0)]
        }

        let inicio = max(0, velas.count - dias)
        return serie.flatMap { nombre, valores, desplazamiento in
            valores.indices.compactMap { i -> Punto? in
                let j = i + desplazamiento
                guard j >= inicio, j < velas.count, let valor = valores[i], valor.isFinite else { return nil }
                return Punto(fecha: Date(timeIntervalSince1970: Double(velas[j].inicio) / 1000),
                             serie: nombre, valor: valor)
            }
        }
    }

    private static func sma(_ datos: [Double], _ n: Int) -> [Double?] {
        ventana(datos.map(Optional.some), n) { $0.reduce(0, +) / Double(n) }
    }

    private static func ventana(_ datos: [Double?], _ n: Int, calcular: ([Double]) -> Double) -> [Double?] {
        datos.indices.map { i in
            guard i + 1 >= n else { return nil }
            let muestra = datos[(i + 1 - n)...i].compactMap { $0 }
            return muestra.count == n ? calcular(muestra) : nil
        }
    }

    private static func suavizar(_ datos: [Double?], _ n: Int, alfa: Double? = nil) -> [Double?] {
        var semilla: [Double] = []
        var anterior: Double?
        let peso = alfa ?? 1 / Double(n)
        return datos.map { dato in
            guard let dato else {
                anterior = nil
                semilla.removeAll()
                return nil
            }
            if let previo = anterior {
                anterior = previo + peso * (dato - previo)
            } else {
                semilla.append(dato)
                if semilla.count == n { anterior = semilla.reduce(0, +) / Double(n) }
            }
            return anterior
        }
    }
}

struct SelectorIndicadoresGrafica: View {
    @Binding var seleccion: Set<IndicadorGrafica>

    var body: some View {
        HStack {
            Text("Indicadores superpuestos").font(.headline)
            Spacer()
            Button("Mostrar los 12") { seleccion = Set(IndicadorGrafica.allCases) }
                .disabled(seleccion.count == IndicadorGrafica.allCases.count)
            Menu("Elegir indicadores", systemImage: "slider.horizontal.3") {
                ForEach(IndicadorGrafica.allCases) { indicador in
                    Toggle(indicador.rawValue, isOn: Binding(
                        get: { seleccion.contains(indicador) },
                        set: { if $0 { seleccion.insert(indicador) } else { seleccion.remove(indicador) } }
                    ))
                }
            }
        }
        if !seleccion.isEmpty {
            Text("El eje vertical muestra el precio. Alligator, Bollinger y Sobres usan ese eje. Los demás indicadores se reescalan al rango visible para comparar su recorrido.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SuperposicionIndicadores: ChartContent {
    let velas: [Vela]
    let dias: Int
    let seleccion: Set<IndicadorGrafica>
    var alCierre = false

    var body: some ChartContent {
        let visibles = velas.suffix(dias)
        let minimo = visibles.map { $0.minimo ?? min($0.apertura, $0.cierre) }.min() ?? 0
        let maximo = visibles.map { $0.maximo ?? max($0.apertura, $0.cierre) }.max() ?? minimo
        let rango = max(maximo - minimo, abs(minimo) * 0.00001)
        ForEach(IndicadorGrafica.allCases.filter { seleccion.contains($0) }) { indicador in
            let puntos = indicador.calcular(velas, dias: dias)
            let inferior = puntos.map(\.valor).min() ?? 0
            let superior = puntos.map(\.valor).max() ?? inferior
            let usaPrecio = [.alligator, .bandas, .sobres].contains(indicador)
            ForEach(puntos) { punto in
                let proporcion = superior > inferior ? (punto.valor - inferior) / (superior - inferior) : 0.5
                let nivel = usaPrecio ? punto.valor : minimo + rango * (0.08 + 0.84 * proporcion)
                let nombre = indicador == .bears ? "Bears Power" : indicador == .bulls ? "Bulls Power" : punto.serie
                LineMark(x: .value("Fecha", punto.fecha.addingTimeInterval(alCierre ? 86_400 : 0)),
                         y: .value("Nivel visual", nivel),
                         series: .value("Indicador", nombre))
                    .foregroundStyle(by: .value("Indicador", nombre))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: usaPrecio ? [] : [3, 3]))
                    .accessibilityLabel(nombre)
                    .accessibilityValue(punto.valor.formatted(.number.precision(.significantDigits(1...6))))
            }
        }
    }
}
