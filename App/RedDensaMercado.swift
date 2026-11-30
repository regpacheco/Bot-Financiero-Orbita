import SwiftUI

struct RedDensaMercado: View {
    private struct Lectura: Decodable {
        struct Validacion: Decodable {
            let accuracy: Double
            let baseline: Double
            let samples: Int
        }
        let inputs: [String]
        let classes: [String]
        let raw: [Double]
        let states: [[Double]]
        let weights: [[[Double]]]
        let biases: [[Double]]
        let epochs: Int
        let validation: Validacion
        let candle_open_ms: Double

        var completa: Bool {
            let counts = [6, 16, 8, 3]
            return states.map(\.count) == counts && inputs.count == 6 && raw.count == 6
                && classes.count == 3 && weights.count == 3 && biases.map(\.count) == [16, 8, 3]
                && weights.indices.allSatisfy { i in
                    weights[i].count == counts[i + 1] && weights[i].allSatisfy { $0.count == counts[i] }
                }
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reducir
    @State private var lectura: Lectura?
    @State private var aviso: String?
    @State private var cargando = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Red densa · BTC/USDT").font(.title2.bold())
                Spacer()
                if cargando { ProgressView().controlSize(.small) }
                Button("Actualizar inferencia") { Task { await cargar() } }.disabled(cargando)
            }
            Text("6 entradas → 16 ReLU → 8 ReLU → 3 Softmax")
            if let lectura {
                Text("MEXC Spot · vela UTC " + Date(timeIntervalSince1970: lectura.candle_open_ms / 1000)
                    .formatted(.iso8601.year().month().day()))
                    .foregroundStyle(.secondary)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducir)) { context in
                    Canvas { ctx, size in
                        dibujar(lectura, ctx, size, reducir ? 0 : context.date.timeIntervalSinceReferenceDate)
                    }
                }
                .frame(height: 420)
                .background(.black, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Red 3D con 33 neuronas y 248 conexiones. La señal fluye de izquierda a derecha.")
                Text("Brillo de cada neurona: activación. Azul y naranja: pesos positivos y negativos. Pulso: aporte de la entrada por su peso. Cada neurona oculta y de salida añade su sesgo.")
                    .foregroundStyle(.secondary)
                Text("Validación · \(lectura.validation.samples) ejemplos · exactitud \(pct(lectura.validation.accuracy)) · clase mayoritaria \(pct(lectura.validation.baseline))")
                    .monospacedDigit()
                Text("\(lectura.epochs) épocas · Adam y entropía cruzada · Clasifica el retorno de la próxima vela con umbral de ±0.5%. Evaluación experimental.")
                    .foregroundStyle(.secondary)
            }
            if let aviso { Text(aviso).foregroundStyle(.orange) }
        }
        .padding(14)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .task { await cargar() }
    }

    private func pct(_ x: Double) -> String { x.formatted(.percent.precision(.fractionLength(1))) }

    private func cargar() async {
        guard !cargando else { return }
        cargando = true
        defer { cargando = false }
        aviso = nil
        let env = ProcessInfo.processInfo.environment
        guard let token = env["BRIDGE_TOKEN"],
              let port = Int(env["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(port),
              let url = URL(string: "http://127.0.0.1:\(port)/academic/dense") else {
            aviso = "Abre Órbita con el lanzador PAPER para consultar el modelo."
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for intento in 0..<4 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { break }
                let nueva = try JSONDecoder().decode(Lectura.self, from: data)
                guard nueva.completa else { break }
                lectura = nueva
                return
            } catch is CancellationError {
                return
            } catch {
                if intento < 3 { try? await Task.sleep(for: .milliseconds(650)) }
            }
        }
        aviso = "No se pudo actualizar la red densa. Revisa el puente PAPER y vuelve a intentar."
    }

    private func dibujar(_ red: Lectura, _ ctx: GraphicsContext, _ size: CGSize, _ tiempo: Double) {
        let headers = ["Entrada · 6", "Oculta 1 · 16", "Oculta 2 · 8", "Salida · 3"]
        let xLayers = [0.23, 0.43, 0.64, 0.79]
        let center = size.height / 2 + 8
        let rotation = tiempo == 0 ? 0.0 : tiempo.truncatingRemainder(dividingBy: 14) / 14 * 2 * .pi
        let points = red.states.enumerated().map { layer, values in
            values.indices.map { index -> (CGPoint, Double) in
                let vertical = (Double(index) / Double(max(values.count - 1, 1)) - 0.5) * (size.height - 105)
                let depth = layer == 0 || layer == 3 ? 0 : 27 * sin(Double(index) * 1.9)
                let angle = 0.58 * sin(rotation)
                let z = vertical * sin(angle) + depth * cos(angle)
                let y = vertical * cos(angle) - depth * sin(angle)
                let scale = 1 / (1 - z / 580)
                return (CGPoint(x: size.width * xLayers[layer] + z * 0.24, y: center + y * scale), scale)
            }
        }
        let pulse = (tiempo / 2.4).truncatingRemainder(dividingBy: 1) * 3
        for layer in red.weights.indices {
            for (dst, weights) in red.weights[layer].enumerated() {
                for (src, w) in weights.enumerated() {
                    let a = points[layer][src].0
                    let b = points[layer + 1][dst].0
                    let tone = w < 0 ? Color.orange : Color.cyan
                    let weight = min(1, abs(w))
                    let edge = Path { path in path.move(to: a); path.addLine(to: b) }
                    ctx.stroke(edge, with: .color(tone.opacity(0.13 + 0.55 * weight)), lineWidth: 0.35 + 1.1 * weight)
                    let t = pulse - Double(layer)
                    if tiempo != 0, (0...1).contains(t) {
                        let contribution = min(1, abs(red.states[layer][src] * w))
                        if contribution > 0.001 {
                            let p = CGPoint(x: a.x + (b.x-a.x)*t, y: a.y + (b.y-a.y)*t)
                            let r = 0.9 + contribution * 1.6
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r)),
                                     with: .color(tone.opacity(0.28 + contribution * 0.72)))
                        }
                    }
                }
            }
        }
        for layer in points.indices {
            ctx.draw(Text(headers[layer]).font(.caption.bold()).foregroundStyle(.white),
                     at: CGPoint(x: size.width * xLayers[layer], y: 22))
            for (i, node) in points[layer].enumerated() {
                let (p, scale) = node
                let value = red.states[layer][i]
                let r = (layer == 0 || layer == 3 ? 6.0 : 3.7) * scale
                let disk = Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r))
                let color = value < 0 ? Color.orange : Color.mint
                ctx.fill(disk, with: .color(.black))
                ctx.fill(disk, with: .color(color.opacity(0.25 + 0.75 * min(1, abs(value)))))
                ctx.stroke(disk, with: .color(.white.opacity(0.8)), lineWidth: 0.7)
                if layer == 0 || layer == 3 {
                    let label = layer == 0
                        ? red.inputs[i] + "  " + red.raw[i].formatted(.number.precision(.significantDigits(3)))
                        : red.classes[i] + "  " + pct(value)
                    ctx.draw(Text(label).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.white),
                             at: CGPoint(x: p.x + (layer == 0 ? -12 : 12), y: p.y),
                             anchor: layer == 0 ? .trailing : .leading)
                }
            }
        }
    }
}
