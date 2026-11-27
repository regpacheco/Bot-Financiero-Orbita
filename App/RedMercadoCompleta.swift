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
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducirMovimiento)) { contexto in
                Canvas(rendersAsynchronously: true) { grafico, size in
                    dibujarMercado(grafico, size, reducirMovimiento ? nil : contexto.date.timeIntervalSinceReferenceDate)
                }
            }
            .frame(height: 320)
            .background(.black, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel("Red animada de todos los pares de mercado")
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

    private func dibujarMercado(_ ctx: GraphicsContext, _ size: CGSize, _ fase: Double?) {
        let centro = CGPoint(x: size.width / 2, y: size.height / 2)
        let reticula = Path { ruta in
            for x in stride(from: 0.0, to: size.width, by: 26) {
                ruta.move(to: CGPoint(x: x, y: 0))
                ruta.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: 0.0, to: size.height, by: 26) {
                ruta.move(to: CGPoint(x: 0, y: y))
                ruta.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        ctx.stroke(reticula, with: .color(lavanda.opacity(0.065)), lineWidth: 0.6)
        for radio in [27.0, 48.0, 76.0] {
            let anillo = Path(ellipseIn: CGRect(x: centro.x - radio, y: centro.y - radio,
                                               width: radio * 2, height: radio * 2))
            ctx.stroke(anillo, with: .color(lavanda.opacity(0.28)),
                       style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
        }
        let halo = Path(ellipseIn: CGRect(x: centro.x - 85, y: centro.y - 85, width: 170, height: 170))
        ctx.fill(halo, with: .radialGradient(Gradient(colors: [.purple.opacity(0.44), .clear]),
                                            center: centro, startRadius: 2, endRadius: 85))
        for (indice, fila) in filas.enumerated() {
            let t = Double(indice + 1) / Double(filas.count + 1)
            let angulo = t * .pi * 5 + (fase ?? 0) * 0.9
            let origen = CGPoint(x: size.width * 0.06, y: 16 + t * (size.height - 32))
            let destino = CGPoint(x: size.width * 0.94, y: size.height - origen.y)
            let amplitud = min(112, size.height * 0.37)
            let c1 = CGPoint(x: size.width * 0.27, y: centro.y + cos(angulo) * amplitud)
            let c2 = CGPoint(x: size.width * 0.73, y: centro.y - cos(angulo) * amplitud)
            let camino = Path { p in
                p.move(to: origen)
                p.addCurve(to: destino, control1: c1, control2: c2)
            }
            let activaciones = fila.diaria?.activaciones ?? []
            let actividad = activaciones.reduce(0) { $0 + abs($1) } / Double(max(1, activaciones.count))
            let color = menta
            let brillo = fila.diaria == nil ? 0.10 : min(0.63, 0.16 + actividad * 0.63)
            ctx.stroke(camino, with: .color(color.opacity(brillo * 0.22)), lineWidth: 4)
            ctx.stroke(camino, with: .color(color.opacity(brillo)), lineWidth: 0.9)
            if let fase, fila.diaria != nil {
                let q = (fase * 0.52 + t * 3).truncatingRemainder(dividingBy: 1)
                let u = 1 - q
                let a = u * u * u
                let b = 3 * u * u * q
                let c = 3 * u * q * q
                let d = q * q * q
                let punto = CGPoint(x: a * origen.x + b * c1.x + c * c2.x + d * destino.x,
                                    y: a * origen.y + b * c1.y + c * c2.y + d * destino.y)
                ctx.fill(Path(ellipseIn: CGRect(x: punto.x - 1.6, y: punto.y - 1.6, width: 3.2, height: 3.2)),
                         with: .color(color))
            }
        }
        ctx.fill(Path(ellipseIn: CGRect(x: centro.x - 4, y: centro.y - 4, width: 8, height: 8)), with: .color(.white))
    }
}
