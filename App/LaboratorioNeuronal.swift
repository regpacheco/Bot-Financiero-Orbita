import SwiftUI

struct LaboratorioNeuronal: View {
    @Binding var par: String
    let fuente: String
    let diaria: RedNeuronal.Lectura?
    let rapida: RedNeuronal.Lectura?
    let sesiones: Int
    let ajustes: Int
    let evaluados: Int
    let ultimoAjuste: Date?

    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    @State private var intradia = false
    @State private var zoom = 1.0
    @GestureState private var giroManual = 0.0

    private let azul = Color(red: 0.77, green: 0.68, blue: 1)
    private let rosa = Color(red: 0.40, green: 0.98, blue: 0.72)
    private var lectura: RedNeuronal.Lectura? { intradia ? rapida : diaria }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Red de mercado").font(.system(size: 32, weight: .bold))
                    Text(intradia ? "MEXC Spot · Próxima cotización" : "\(fuente) · Próximo cierre diario")
                        .font(.callout.monospaced()).foregroundStyle(azul)
                }
                Spacer()
            }
            HStack {
                Picker("Par", selection: $par) {
                    ForEach(Mercado.pares, id: \.self) { Text($0).tag($0) }
                }.frame(maxWidth: 225)
                Spacer()
                Picker("Red", selection: $intradia) {
                    Text("Histórica").tag(false)
                    Text("Por cotización").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 320)
            }
            HStack(spacing: 10) {
                contador("Sesiones históricas", sesiones)
                contador("Ajustes por cotización", ajustes)
                contador("Pronósticos resueltos", evaluados)
            }
            if let lectura {
                HStack {
                    Text("\(lectura.entradas.count) entradas")
                    Spacer()
                    Text("\(lectura.activaciones.count) neuronas Swish")
                    Spacer()
                    Text("\(lectura.pesosEntrada.count + lectura.pesosSalida.count) fibras · 1 salida")
                }.font(.caption.monospaced()).foregroundStyle(.secondary)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducirMovimiento)) { tiempo in
                    let fase = !reducirMovimiento ? tiempo.date.timeIntervalSinceReferenceDate : 0
                    let lapso = ultimoAjuste.map { tiempo.date.timeIntervalSince($0) } ?? 10
                    dibujar(lectura, fase: fase, pulso: intradia && fase != 0 ? max(0, 1 - lapso) : 0)
                }
                .scaleEffect(zoom)
                .frame(height: 360)
                .clipped()
                .gesture(DragGesture().updating($giroManual) { gesto, giro, _ in
                    giro = gesto.translation.width * 0.012
                })
                .accessibilityLabel("Conexiones de la red de \(par). Lavanda para pesos positivos y verde menta para negativos.")
                HStack {
                    Text("El grosor indica el peso y el brillo indica la actividad. Arrastra para girar.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Slider(value: $zoom, in: 1...1.6) { Text("Zoom") }.frame(width: 155)
                }
                LabeledContent("Pronóstico de la red",
                               value: intradia
                               ? decimal(lectura.pronostico * RedNeuronal.escalaObjetivo) + " pb"
                               : lectura.pronostico.formatted(.percent.precision(.fractionLength(3))))
                    .fontWeight(.semibold)
            } else {
                Text(intradia ? "Esperando cotizaciones consecutivas de MEXC para \(par)." : "Esperando historial y un modelo entrenado para \(par).")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .padding(22)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(.linearGradient(colors: [Color(red: 0.045, green: 0.072, blue: 0.085),
                                               Color(red: 0.018, green: 0.024, blue: 0.041)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(azul.opacity(0.25)) }
        }
    }

    private func contador(_ etiqueta: String, _ valor: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(valor.formatted()).font(.title2.monospacedDigit().bold()).foregroundStyle(azul)
            Text(etiqueta).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func decimal(_ x: Double) -> String {
        x.formatted(.number.precision(.fractionLength(4)))
    }

    private func dibujar(_ red: RedNeuronal.Lectura, fase: Double, pulso: Double) -> some View {
        Canvas(opaque: false, rendersAsynchronously: true) { contexto, size in
            func punto(_ indice: Int, total: Int, x: Double) -> CGPoint {
                CGPoint(x: x * size.width, y: 14 + Double(indice + 1) / Double(total + 1) * (size.height - 28))
            }
            func linea(_ a: CGPoint, _ b: CGPoint, peso: Double, activa: Bool, actividad: Double, indice: Int) {
                let tono = peso >= 0 ? azul : rosa
                let fuerza = min(1, abs(peso) * 2)
                let desvio = sin(Double(indice) * 1.61) * 34
                let control = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + desvio)
                let curva = Path { p in
                    p.move(to: a)
                    p.addQuadCurve(to: b, control: control)
                }
                let intensidad = activa ? min(0.68, 0.26 + actividad * 0.45) : 0.085
                contexto.stroke(curva, with: .color(tono.opacity(intensidad * 0.15)), lineWidth: 4)
                contexto.stroke(curva, with: .color(tono.opacity(intensidad)), lineWidth: 0.4 + fuerza * 1.1)
                guard activa, fase != 0, actividad > 0.001 else { return }
                let t = (fase * (0.42 + fuerza * 0.35) + Double(indice) * 0.071).truncatingRemainder(dividingBy: 1)
                let u = 1 - t
                let frente = CGPoint(x: u * u * a.x + 2 * u * t * control.x + t * t * b.x,
                                     y: u * u * a.y + 2 * u * t * control.y + t * t * b.y)
                let brillo = min(1, 0.42 + actividad * 0.25 + pulso * 0.3)
                contexto.fill(Path(ellipseIn: CGRect(x: frente.x - 2, y: frente.y - 2, width: 4, height: 4)), with: .color(tono.opacity(brillo)))
            }
            func nodo(_ centro: CGPoint, valor: Double, activo: Bool) {
                let tono = valor >= 0 ? azul : rosa
                let fuerza = min(1, abs(valor))
                let radio = (activo ? 6.0 : 3.0) + fuerza * 3
                contexto.fill(Path(ellipseIn: CGRect(x: centro.x - radio * 2, y: centro.y - radio * 2, width: radio * 4, height: radio * 4)),
                              with: .color(tono.opacity(0.07 + fuerza * 0.15)))
                contexto.fill(Path(ellipseIn: CGRect(x: centro.x - radio, y: centro.y - radio, width: radio * 2, height: radio * 2)),
                              with: .color(tono.opacity(0.42 + fuerza * 0.58)))
            }
            let ins = red.entradas.indices.map { punto($0, total: red.entradas.count, x: 0.06) }
            let ocultas = red.activaciones.indices.map { i in
                let base = punto(i, total: red.activaciones.count, x: 0.53)
                let angulo = Double(i) * 0.94 + fase * 0.67 + giroManual
                return CGPoint(x: base.x + cos(angulo) * size.width * 0.13,
                               y: base.y + sin(angulo) * 10)
            }
            let salida = CGPoint(x: size.width * 0.94, y: size.height / 2)
            for h in ocultas.indices {
                for j in ins.indices {
                    let peso = red.pesosEntrada[h * ins.count + j]
                    linea(ins[j], ocultas[h], peso: peso, activa: abs(peso * red.entradas[j]) > 0.035, actividad: abs(peso * red.entradas[j]), indice: j)
                }
                linea(ocultas[h], salida, peso: red.pesosSalida[h], activa: true,
                      actividad: abs(red.activaciones[h] * red.pesosSalida[h]), indice: h)
            }
            for j in ins.indices { nodo(ins[j], valor: red.entradas[j], activo: false) }
            for h in ocultas.indices { nodo(ocultas[h], valor: red.activaciones[h], activo: abs(red.activaciones[h]) > 0.02) }
            let halo = Path(ellipseIn: CGRect(x: salida.x - 38, y: salida.y - 38, width: 76, height: 76))
            contexto.fill(halo, with: .radialGradient(
                Gradient(colors: [.white.opacity(0.8), .purple.opacity(0.28 + 0.3 * pulso), .clear]),
                center: salida, startRadius: 1, endRadius: 38))
            contexto.fill(Path(ellipseIn: CGRect(x: salida.x - 4, y: salida.y - 4, width: 8, height: 8)), with: .color(.white))
        }
        .background(.black, in: RoundedRectangle(cornerRadius: 14))
    }
}
