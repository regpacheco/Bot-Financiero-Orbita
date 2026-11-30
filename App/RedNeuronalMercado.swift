import SwiftUI

struct RedNeuronalMercado: View {
    private struct Lectura: Decodable, Sendable {
        struct Validacion: Decodable, Sendable {
            let accuracy: Double
            let baseline: Double
            let samples: Int
        }
        let symbol: String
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
    let pares: [String]
    @State private var lecturas: [String: Lectura] = [:]
    @State private var parSeleccionado: String?
    @State private var sinDatos: Set<String> = []

    private var lectura: Lectura? {
        if let parSeleccionado { return lecturas[parSeleccionado] }
        return pares.lazy.compactMap { lecturas[$0] }.first
    }
    @State private var aviso: String?
    @State private var cargando = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Red neuronal").font(.title2.bold())
                Spacer()
                if cargando { ProgressView().controlSize(.small) }
                Button("Actualizar inferencia") { Task { await cargar() } }.disabled(cargando)
            }
            Text("6 entradas → 16 ReLU → 8 ReLU → 3 Softmax")
            Text("Pares con inferencia: \(lecturas.count) de \(pares.count) · Modelo experimental entrenado con BTC/USDT")
                .foregroundStyle(.secondary)
            listaDePares
            Text("Probabilidades en orden: Comprar · Mantener · Vender. Selecciona un par para seguir sus activaciones en 3D.")
                .foregroundStyle(.secondary)
            if let lectura { detalle(lectura) }
            if let aviso { Text(aviso).foregroundStyle(.orange) }
        }
        .padding(14)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .task { await cargar() }
    }

    private var listaDePares: some View {
        let columnas = [GridItem(.adaptive(minimum: 155), spacing: 6)]
        return LazyVGrid(columns: columnas, alignment: .leading, spacing: 6) {
            ForEach(pares, id: \.self) { par in
                if let dato = lecturas[par] {
                    tarjeta(par, dato: dato)
                } else {
                    Text(par + (sinDatos.contains(par) ? " · sin datos" : " · esperando"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tarjeta(_ par: String, dato: Lectura) -> some View {
        let probabilidades = dato.states[3]
        let resumen = probabilidades.map(pct).joined(separator: " · ")
        let acciones = zip(dato.classes, probabilidades).map { nombre, valor in
            nombre + " " + pct(valor)
        }.joined(separator: ", ")
        let color: Color = lectura?.symbol == par ? .mint : .secondary
        return Button {
            parSeleccionado = par
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(par).fontWeight(.semibold)
                Text(resumen).monospacedDigit().font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(color)
        .accessibilityLabel(Text(par + " · " + acciones))
    }

    @ViewBuilder private func detalle(_ lectura: Lectura) -> some View {
        Text("Inferencia 3D · " + lectura.symbol).font(.headline)
        Text("MEXC Spot · vela UTC " + Date(timeIntervalSince1970: lectura.candle_open_ms / 1000)
            .formatted(.iso8601.year().month().day()))
            .foregroundStyle(.secondary)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducir)) { context in
            Canvas { ctx, size in
                dibujar(lectura, ctx, size, reducir ? 0 : context.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(height: 495)
        .background(.black, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("Red 3D con 33 neuronas y 248 conexiones. Las capas intermedias muestran cada unidad y su activación. La señal fluye de izquierda a derecha.")
        Text("Brillo de cada neurona: activación. Azul y naranja: pesos positivos y negativos. Pulso: aporte de la entrada por su peso. Cada neurona intermedia y de salida añade su sesgo.")
            .foregroundStyle(.secondary)
        Text("Validación · \(lectura.validation.samples) ejemplos · exactitud \(pct(lectura.validation.accuracy)) · clase mayoritaria \(pct(lectura.validation.baseline))")
            .monospacedDigit()
        Text("\(lectura.epochs) épocas · Adam y entropía cruzada · Clasifica el retorno de la próxima vela con umbral de ±0.5%. Evaluación experimental.")
            .foregroundStyle(.secondary)
    }

    private func pct(_ x: Double) -> String { x.formatted(.percent.precision(.fractionLength(1))) }

    private func cargar() async {
        guard !cargando else { return }
        cargando = true
        ProcesoPuentePaper.compartido.iniciar()
        defer { cargando = false }
        aviso = nil
        let env = ProcessInfo.processInfo.environment
        guard let token = env["BRIDGE_TOKEN"],
              let port = Int(env["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(port),
              let base = URL(string: "http://127.0.0.1:\(port)/academic/dense") else {
            aviso = "Abre Órbita con el lanzador PAPER para consultar el modelo."
            return
        }
        sinDatos = []
        for start in stride(from: 0, to: pares.count, by: 4) {
            if Task.isCancelled { return }
            let batch = pares[start..<min(start + 4, pares.count)]
            await withTaskGroup(of: (String, Lectura?).self) { group in
                for par in batch {
                    group.addTask { (par, await Self.consultar(par, base: base, token: token)) }
                }
                for await (par, dato) in group {
                    if let dato { lecturas[par] = dato }
                    else {
                        lecturas.removeValue(forKey: par)
                        sinDatos.insert(par)
                    }
                }
            }
        }
        if let parSeleccionado, lecturas[parSeleccionado] == nil { self.parSeleccionado = nil }
        if lecturas.isEmpty {
            aviso = "No se pudo actualizar la red neuronal. Revisa el puente PAPER y vuelve a intentar."
        }
    }

    nonisolated private static func consultar(_ par: String, base: URL, token: String) async -> Lectura? {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        parts.queryItems = [URLQueryItem(name: "symbol", value: par)]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 16)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for intento in 0..<3 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                let dato = try JSONDecoder().decode(Lectura.self, from: data)
                return dato.completa && dato.symbol == par ? dato : nil
            } catch is CancellationError {
                return nil
            } catch {
                if intento < 2 { try? await Task.sleep(for: .milliseconds(550)) }
            }
        }
        return nil
    }

    private func dibujar(_ red: Lectura, _ ctx: GraphicsContext, _ size: CGSize, _ tiempo: Double) {
        let headers = ["Entrada · 6", "Capa 1 · 16", "Capa 2 · 8", "Salida · 3"]
        let xLayers = [0.23, 0.43, 0.64, 0.79]
        let center = size.height / 2 + 8
        let rotation = tiempo == 0 ? 0.0 : tiempo.truncatingRemainder(dividingBy: 14) / 14 * 2 * .pi
        let points = red.states.enumerated().map { layer, values in
            values.indices.map { index -> (CGPoint, Double) in
                let vertical = (Double(index) / Double(max(values.count - 1, 1)) - 0.5) * (size.height - 158)
                let depth = layer == 0 || layer == 3 ? 0 : 9 * sin(Double(index) * 1.9)
                let angle = 0.42 * sin(rotation)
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
                } else {
                    let number = value.formatted(.number.precision(.fractionLength(2)))
                    let label = "N\(i + 1)  \(number)"
                    let area = CGRect(x: p.x + 8, y: p.y - 7, width: 64, height: 14)
                    ctx.fill(Path(roundedRect: area, cornerRadius: 3), with: .color(.black.opacity(0.88)))
                    ctx.draw(Text(label).font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white), at: CGPoint(x: p.x + 12, y: p.y), anchor: .leading)
                }
            }
        }
    }
}
