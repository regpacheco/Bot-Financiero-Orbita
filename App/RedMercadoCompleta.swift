import SwiftUI

struct RedMercadoCompleta: View {
    struct Fila: Identifiable {
        let par: String
        let precio: Double?
        let diaria: RedNeuronal.Lectura?
        let rapida: RedNeuronal.Lectura?
        let pronostico: Double?
        let decision: DecisionMercadoPaper?
        var accion: DecisionMercadoPaper.Accion? { decision?.accion }
        var id: String { par }
    }

    let filas: [Fila]
    let fuente: String
    let fecha: Date?
    let aprendizaje: AnyView
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    private let lavanda = Color(red: 0.77, green: 0.68, blue: 1)
    private let menta = Color(red: 0.40, green: 0.98, blue: 0.72)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            panelMercado
            PanelModeloAcademico()
            if ProcessInfo.processInfo.environment["ORBITA_ACADEMIC_PAPER"] == "1" {
                PanelPuentePaper()
            }
            HStack(spacing: 8) {
                metrica("Velas y rasgos", filas.filter { $0.diaria != nil }.count, lavanda)
                metrica("Pronósticos", filas.filter { $0.pronostico != nil }.count, lavanda)
                metrica("Comprar / vender", filas.filter { $0.accion == .comprar || $0.accion == .vender }.count, menta)
                metrica("Mantener", filas.filter { $0.accion == .mantener }.count, .orange)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducirMovimiento)) { contexto in
                Canvas(rendersAsynchronously: true) { grafico, size in
                    dibujarMercado(grafico, size, reducirMovimiento ? nil : contexto.date.timeIntervalSinceReferenceDate)
                }
            }
            .frame(height: 480)
            .background(.black, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel("Dona 3D. Los datos de MEXC entran desde afuera y se concentran en el anillo de decisiones PAPER.")
            aprendizaje
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Par")
                    Text("MEXC · USDT")
                    Text("Red diaria")
                    Text("Por cotización")
                    Text("Próx. cotización")
                    Text("Señal diaria")
                    Text("PAPER")
                }.fontWeight(.semibold).foregroundStyle(.secondary)
                ForEach(filas) { fila in
                    GridRow {
                        Text(fila.par).fontWeight(.semibold)
                        Text(fila.precio.map { $0.formatted(.number.precision(.significantDigits(1...9))) } ?? "—")
                        barras(fila.diaria?.activaciones ?? [], nombre: "Red diaria de " + fila.par)
                        barras(fila.rapida?.activaciones ?? [], nombre: "Red por cotización de " + fila.par)
                        Text(fila.rapida.map { numero($0.pronostico * RedNeuronal.escalaObjetivo) + " pb" } ?? "—")
                        Text(fila.pronostico.map { $0.formatted(.percent.precision(.fractionLength(3))) } ?? "—")
                        Text(fila.accion?.rawValue ?? "—")
                            .foregroundStyle(fila.accion == .comprar ? .green : fila.accion == .vender ? menta : .secondary)
                    }
                    if let decision = fila.decision {
                        Text(decision.motivo).foregroundStyle(.secondary).gridCellColumns(7)
                    }
                    Divider()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.caption, design: .monospaced))
        .padding(18)
        .background(Color(red: 0.023, green: 0.032, blue: 0.052), in: RoundedRectangle(cornerRadius: 14))
    }

    private var panelMercado: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Red de mercado").font(.largeTitle.bold())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text(fuente)
                    Text(fecha.map { $0.formatted(date: .omitted, time: .standard) } ?? "Esperando cotizaciones MEXC")
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                metrica("Pares", filas.count, lavanda)
                metrica("Cotizando", filas.filter { $0.precio != nil }.count, menta)
                metrica("Señales", filas.filter { $0.pronostico != nil }.count, lavanda)
                metrica("Decisiones", filas.filter { $0.decision != nil }.count, menta)
            }
            Text("Las barras muestran la actividad neuronal por par.")
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(red: 0.035, green: 0.046, blue: 0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func metrica(_ titulo: String, _ valor: Int, _ tono: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo).foregroundStyle(.secondary)
            Text(valor.formatted()).font(.title2.monospacedDigit().weight(.semibold)).foregroundStyle(tono)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tono.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
    }

    private func numero(_ valor: Double) -> String {
        valor.formatted(.number.precision(.fractionLength(4)))
    }

    @ViewBuilder private func barras(_ valores: [Double], nombre: String) -> some View {
        if valores.isEmpty {
            Text("Sin muestra").foregroundStyle(.secondary)
        } else {
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(valores.indices, id: \.self) { indice in
                    let valor = valores[indice]
                    let nivel = min(abs(valor), 2) / 2
                    RoundedRectangle(cornerRadius: 1)
                        .fill((valor >= 0 ? lavanda : menta).opacity(0.26 + nivel * 0.74))
                        .frame(height: 3 + nivel * 13)
                }
            }.frame(minWidth: 72, idealWidth: 110, maxWidth: 160, minHeight: 16)
                .accessibilityLabel(nombre + ", \(valores.count) activaciones")
        }
    }

    private struct Punto3D {
        let x: Double
        let y: Double
        let z: Double

    }

    private static let polvo: [(x: Double, y: Double, z: Double, luz: Double)] = (0..<380).map { i in
        func muestra(_ semilla: Int) -> Double {
            let n = sin(Double(i + 1) * 12.9898 + Double(semilla) * 78.233) * 43758.5453
            return n - floor(n)
        }
        let radio = pow(muestra(1), 1.55)
        let angulo = muestra(2) * 2 * Double.pi
        return (cos(angulo) * radio, sin(angulo) * radio, (muestra(3) - 0.5) * radio, muestra(4))
    }

    private func dibujarMercado(_ ctx: GraphicsContext, _ size: CGSize, _ fase: Double?) {
        let tiempo = fase ?? 0
        let escala = min(size.width * 0.32, size.height * 0.36)
        let centro = CGPoint(x: size.width / 2, y: size.height / 2)
        let plata = Color(red: 0.80, green: 0.87, blue: 1)
        let inclinacion = 0.58 + 0.14 * sin(tiempo * 0.35)
        let acciones: [DecisionMercadoPaper.Accion] = [.comprar, .mantener, .vender]
        let colores: [Color] = [menta, plata, Color(red: 1, green: 0.64, blue: 0.76)]
        let vuelta = 2 * Double.pi

        func toro(_ u: Double, _ v: Double, grosor: Double) -> Punto3D {
            let r = 0.95 + grosor * cos(v)
            return Punto3D(x: r * cos(u), y: r * sin(u), z: grosor * sin(v))
        }
        func proyectar(_ p: Punto3D) -> CGPoint {
            let profundidad = p.y * cos(inclinacion) + p.z * sin(inclinacion)
            let factor = escala / (1 - profundidad * 0.16)
            let vertical = p.y * sin(inclinacion) - p.z * cos(inclinacion)
            return CGPoint(x: centro.x + factor * (p.x + vertical * 0.16),
                           y: centro.y + factor * (vertical - p.x * 0.12))
        }
        func luz(_ punto: CGPoint, radio: Double, color: Color, brillo: Double) {
            let area = CGRect(x: punto.x - radio, y: punto.y - radio, width: radio * 2, height: radio * 2)
            ctx.fill(Path(ellipseIn: area), with: .color(color.opacity(brillo)))
        }

        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [Color(red: 0.023, green: 0.035, blue: 0.065), .black]),
            center: centro, startRadius: 0, endRadius: escala * 2.1))

        for (i, fila) in filas.enumerated() where fila.precio != nil || fila.diaria != nil {
            let angulo = vuelta * Double(i) / Double(max(1, filas.count))
            let fasePar = Double(i) * 0.61803398875
            let destino = angulo + 0.48
            let indice = acciones.firstIndex { $0 == fila.accion }
            let color = indice.map { colores[$0] } ?? plata
            let entrada = 1.52 + Double(i % 4) * 0.08
            func punto(_ t: Double) -> CGPoint {
                let r = entrada + (1.23 - entrada) * t
                let a = angulo + (destino - angulo) * t * t
                return proyectar(Punto3D(x: r * cos(a), y: r * sin(a), z: (1 - t) * sin(fasePar * 7) * 0.47))
            }
            let camino = Path { p in
                p.move(to: punto(0))
                for j in 1...16 { p.addLine(to: punto(Double(j) / 16)) }
            }
            ctx.stroke(camino, with: .color(color.opacity(fila.diaria == nil ? 0.10 : 0.30)), lineWidth: 0.7)
            luz(punto(0), radio: 1.45, color: plata, brillo: 0.64)
            let ciclo = tiempo * 0.18 + fasePar
            let avance = (ciclo - floor(ciclo)) * 2.9
            if avance < 1 {
                luz(punto(avance), radio: 3.4, color: color, brillo: 0.23)
                luz(punto(avance), radio: 1.5, color: .white, brillo: 0.96)
            } else if indice != nil {
                let progreso = avance - 1
                let pulso = proyectar(toro(destino + progreso * 1.7, progreso * (3.4 + 0.6 * sin(fasePar)), grosor: 0.28))
                luz(pulso, radio: 5, color: color, brillo: 0.22)
                luz(pulso, radio: 1.75, color: .white, brillo: 0.95)
            }
        }

        var halo = ctx
        halo.addFilter(.blur(radius: 10))
        let anillo = Path { p in
            for i in 0...96 {
                let punto = proyectar(toro(vuelta * Double(i) / 96, 0, grosor: 0))
                if i == 0 { p.move(to: punto) } else { p.addLine(to: punto) }
            }
            p.closeSubpath()
        }
        halo.stroke(anillo, with: .color(plata.opacity(0.16)), lineWidth: escala * 0.27)
        for banda in 0..<9 {
            for (i, grano) in Self.polvo.enumerated() {
                let u = Double(i) * 2.399963 + Double(banda) * 0.31 + tiempo * (0.13 + Double(banda) * 0.003)
                let v = Double(banda) * vuelta / 9 + grano.x * 0.9 + sin(u * 3) * 0.19
                let grosor = 0.22 + 0.14 * grano.luz + grano.z * 0.12
                let punto = proyectar(toro(u, v, grosor: grosor))
                let frente = 0.5 + 0.5 * sin(u)
                let brillo = (0.14 + 0.68 * grano.luz) * (0.38 + frente * 0.62)
                luz(punto, radio: 0.34 + 1.05 * pow(grano.luz, 4), color: plata, brillo: brillo)
            }
        }

        func texto(_ contenido: String, x: Double, y: Double, color: Color) {
            ctx.draw(Text(contenido).font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(color), at: CGPoint(x: x, y: y))
        }
        texto("MEXC SPOT → ANILLO PAPER", x: centro.x, y: 22, color: plata)
        for (i, accion) in acciones.enumerated() {
            let cuenta = filas.count { $0.accion == accion }
            texto("\(accion.rawValue) \(cuenta)", x: centro.x + Double(i - 1) * min(size.width / 3, 126),
                  y: size.height - 22, color: colores[i])
        }
    }
}
