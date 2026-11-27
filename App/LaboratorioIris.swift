import Charts
import SwiftUI

struct LaboratorioIris: View {
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    @State private var resultado: RedIris.Resultado?
    @State private var entrenando = false
    private let menta = Color(red: 0.55, green: 0.96, blue: 0.78)
    @State private var medidas = [5.1, 3.5, 1.4, 0.2]
    private let nombres = ["Largo del sépalo", "Ancho del sépalo", "Largo del pétalo", "Ancho del pétalo"]
    private let rangos = [4.3...7.9, 2.0...4.4, 1.0...6.9, 0.1...2.5]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Red multicapa · Iris").font(.largeTitle.bold())
                    Text("4 medidas → 8 ReLU → 6 ReLU → 3 Softmax")
                        .font(.headline.monospaced()).foregroundStyle(menta)
                }
                Spacer()
            }
            if let resultado {
                let capas = resultado.red.flujo(medidas)
                let probabilidades = capas[3]
                let clase = probabilidades.indices.max { probabilidades[$0] < probabilidades[$1] } ?? 0
                HStack {
                    Spacer()
                    Text("\(capas.reduce(0) { $0 + $1.count }) nodos · \(resultado.red.pesos.reduce(0) { $0 + $1.count }) conexiones")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducirMovimiento)) { contexto in
                    let fase = reducirMovimiento ? nil : contexto.date.timeIntervalSinceReferenceDate
                    diagrama(capas, pesos: resultado.red.pesos, tiempo: fase)
                }.frame(height: 405)
                    .accessibilityLabel("Red Iris: cuatro medidas, dos capas ReLU y tres salidas Softmax.")
                HStack(spacing: 12) {
                    estadoCapa("Primera capa oculta", valores: capas[1])
                    estadoCapa("Segunda capa oculta", valores: capas[2])
                }
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Medidas de entrada").foregroundStyle(menta)
                        ForEach(nombres.indices, id: \.self) { i in
                            HStack {
                                Slider(value: $medidas[i], in: rangos[i], step: 0.1) { Text(nombres[i]) }
                                Text(medidas[i].formatted(.number.precision(.fractionLength(1))) + " cm")
                                    .monospacedDigit().frame(width: 76, alignment: .trailing)
                            }
                        }
                    }.frame(maxWidth: .infinity)
                    Divider()
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Predicción · \(RedIris.clases[clase])").foregroundStyle(menta)
                        ForEach(probabilidades.indices, id: \.self) { i in
                            LabeledContent(RedIris.clases[i], value: probabilidades[i].formatted(.percent.precision(.fractionLength(1))))
                            ProgressView(value: probabilidades[i]).tint(i == clase ? menta : .purple)
                        }
                        LabeledContent("Aciertos en prueba", value: "\(resultado.aciertos) de \(resultado.prueba)")
                    }.frame(width: 220)
                }.font(.system(.caption, design: .monospaced))
                    .padding(12)
                    .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                DisclosureGroup("Entropía cruzada · \(resultado.perdida.count) épocas") {
                    Chart(resultado.perdida.indices, id: \.self) { i in
                        LineMark(x: .value("Época", i + 1), y: .value("Pérdida", resultado.perdida[i]))
                            .foregroundStyle(Color.cyan)
                    }.frame(height: 125)
                }
            }
            HStack {
                Button("Entrenar con Adam") { iniciar() }.disabled(entrenando)
                if entrenando { ProgressView("Entrenando…").controlSize(.small) }
                Spacer()
                Link("Datos Iris · UC Irvine", destination: URL(string: "https://doi.org/10.24432/C56C76")!)
            }
        }
        .padding(22)
        .background(Color(red: 0.035, green: 0.046, blue: 0.06), in: RoundedRectangle(cornerRadius: 12))
        .task { if resultado == nil { iniciar() } }
    }

    private func estadoCapa(_ titulo: String, valores: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let activas = valores.filter { $0 > 0 }.count
            LabeledContent(titulo, value: "\(activas) de \(valores.count) activas")
            HStack(spacing: 5) {
                ForEach(valores.indices, id: \.self) { i in
                    let activa = valores[i] > 0
                    Text("N\(i + 1)").frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .foregroundStyle(activa ? menta : Color.secondary)
                        .background(activa ? menta.opacity(0.16) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityLabel("Neurona \(i + 1), \(activa ? "activa" : "inactiva")")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.caption.monospaced())
    }

    private func iniciar() {
        guard !entrenando else { return }
        entrenando = true
        Task {
            resultado = await Task.detached(priority: .userInitiated) { RedIris.entrenar() }.value
            entrenando = false
        }
    }

    private func diagrama(_ capas: [[Double]], pesos: [[Double]], tiempo: Double?) -> some View {
        Canvas(opaque: true, rendersAsynchronously: true) { contexto, size in
            let azul = Color(red: 0.74, green: 0.56, blue: 1)
            let ambar = Color(red: 0.46, green: 0.94, blue: 0.77)
            let centro = CGPoint(x: size.width / 2, y: size.height * 0.52)
            let area = Path(CGRect(origin: .zero, size: size))
            contexto.fill(area, with: .radialGradient(
                Gradient(colors: [Color(red: 0.08, green: 0.15, blue: 0.24), Color(red: 0.015, green: 0.028, blue: 0.065)]),
                center: centro, startRadius: 15, endRadius: size.width * 0.62))
            let giro = (tiempo ?? 0) * 0.43
            let radio = min(size.height * 0.29, size.width * 0.21)
            func proyectar(_ tramo: Double, _ angulo: Double) -> (punto: CGPoint, frente: Double) {
                let frente = cos(angulo)
                let perspectiva = 1 + frente * 0.18
                return (CGPoint(x: size.width * (0.12 + tramo * 0.76) + frente * min(38, size.width * 0.063),
                                y: centro.y + sin(angulo) * radio * perspectiva), frente)
            }
            for i in 0..<85 {
                let x = Double((i * 137 + 19) % 863) / 863 * size.width
                let y = Double((i * 283 + 73) % 907) / 907 * size.height
                contexto.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)),
                              with: .color(azul.opacity(i.isMultiple(of: 7) ? 0.45 : 0.16)))
            }
            for indice in 0..<2 {
                let guia = Path { p in
                    for paso in 0...96 {
                        let tramo = Double(paso) / 96
                        let punto = proyectar(tramo, giro + tramo * 2 * .pi + Double(indice) * .pi).punto
                        if paso == 0 { p.move(to: punto) } else { p.addLine(to: punto) }
                    }
                }
                contexto.stroke(guia, with: .color(azul.opacity(0.19)), style: .init(lineWidth: 1, dash: [2, 5]))
            }
            let puntos = capas.indices.map { c in
                capas[c].indices.map { i in
                    return proyectar(Double(c) / 3, giro + Double(c) * 2 * .pi / 3
                               + Double(i) * 2 * .pi / Double(capas[c].count))
                }
            }
            var halo = contexto
            halo.addFilter(.blur(radius: 4))
            for c in pesos.indices {
                for j in puntos[c + 1].indices {
                    for i in puntos[c].indices {
                        let peso = pesos[c][j * puntos[c].count + i]
                        let origen = puntos[c][i].punto
                        let destino = puntos[c + 1][j].punto
                        let tono = peso >= 0 ? azul : ambar
                        let fuerza = min(1, abs(peso * capas[c][i]))
                        let dx = (destino.x - origen.x) * 0.52
                        let torsion = (puntos[c][i].frente - puntos[c + 1][j].frente) * 35
                        let controlA = CGPoint(x: origen.x + dx, y: origen.y + torsion)
                        let controlB = CGPoint(x: destino.x - dx, y: destino.y + torsion)
                        let curva = Path { p in
                            p.move(to: origen)
                            p.addCurve(to: destino, control1: controlA, control2: controlB)
                        }
                        halo.stroke(curva, with: .color(tono.opacity(fuerza * 0.33)), lineWidth: 5)
                        contexto.stroke(curva, with: .color(tono.opacity(0.12 + fuerza * 0.67)), lineWidth: 0.65 + fuerza * 1.6)
                        if let tiempo, fuerza > 0.12 {
                            let fase = (tiempo * 0.72 - Double(c) / 3 + Double(i * 7 + j * 3) * 0.071).truncatingRemainder(dividingBy: 1)
                            let resto = 1 - fase
                            let a = resto * resto * resto
                            let b = 3 * resto * resto * fase
                            let d = 3 * resto * fase * fase
                            let e = fase * fase * fase
                            let frente = CGPoint(x: a * origen.x + b * controlA.x + d * controlB.x + e * destino.x,
                                                 y: a * origen.y + b * controlA.y + d * controlB.y + e * destino.y)
                            halo.fill(Path(ellipseIn: CGRect(x: frente.x - 5, y: frente.y - 5, width: 10, height: 10)), with: .color(tono))
                            contexto.fill(Path(ellipseIn: CGRect(x: frente.x - 1.7, y: frente.y - 1.7, width: 3.4, height: 3.4)), with: .color(.white.opacity(0.88)))
                        }
                    }
                }
            }
            for c in puntos.indices {
                for i in puntos[c].indices.sorted(by: { puntos[c][$0].frente < puntos[c][$1].frente }) {
                    let (p, frente) = puntos[c][i]
                    let intensidad = min(1, abs(capas[c][i]))
                    let color = c == 3 ? ambar : azul
                    let r = 4.5 + intensidad * 3 + frente * 1.3
                    let circulo = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                    halo.stroke(circulo, with: .color(color.opacity(0.5 + intensidad * 0.5)), lineWidth: 6)
                    contexto.fill(circulo, with: .color(Color(red: 0.04, green: 0.08, blue: 0.15)))
                    contexto.stroke(circulo, with: .color(color.opacity(0.48 + intensidad * 0.52)), lineWidth: 1.5)
                    let etiqueta = c == 0 ? ["Sépalo L", "Sépalo A", "Pétalo L", "Pétalo A"][i]
                        : c == 3 ? RedIris.clases[i] : "N\(i + 1)"
                    contexto.draw(Text(etiqueta).font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.88)),
                                  at: CGPoint(x: p.x, y: p.y - r - 8))
                    if intensidad > 0.02 {
                        contexto.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
                                      with: .color(.white.opacity(0.35 + intensidad * 0.65)))
                    }
                }
            }
            let etiquetas = ["4 MEDIDAS", "8 · ReLU", "6 · ReLU", "3 · SOFTMAX"]
            for c in etiquetas.indices {
                contexto.draw(Text(etiquetas[c]).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(c == 3 ? ambar : azul),
                              at: CGPoint(x: size.width * (0.12 + Double(c) / 3 * 0.76), y: size.height - 24))
            }
        }
        .clipShape(.rect(cornerRadius: 12))
    }
}
