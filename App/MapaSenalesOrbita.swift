import SwiftUI

struct MapaSenalesOrbita: View {
    let senales: [Senal]
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento
    private let menta = Color(red: 0.45, green: 0.98, blue: 0.78)
    private let lavanda = Color(red: 0.75, green: 0.63, blue: 1)

    var body: some View {
        if senales.isEmpty {
            Text("Esperando pronósticos.").foregroundStyle(.secondary)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reducirMovimiento)) { contexto in
                let giro = reducirMovimiento ? 0 : contexto.date.timeIntervalSinceReferenceDate * 0.24
                Canvas(rendersAsynchronously: true) { ctx, size in
                    let centro = CGPoint(x: size.width * 0.58, y: size.height * 0.50)
                    let radio = min(size.height * 0.36, size.width * 0.30)
                    let nube = Path(ellipseIn: CGRect(x: centro.x - radio * 2, y: centro.y - radio,
                                                     width: radio * 4, height: radio * 2))
                    ctx.fill(nube, with: .radialGradient(Gradient(colors: [lavanda.opacity(0.24), .clear]),
                                                         center: centro, startRadius: 0, endRadius: radio * 1.8))
                    for i in senales.indices {
                        let senal = senales[i]
                        let tono = senal.pronostico >= 0 ? menta : lavanda
                        let fuerza = min(1, abs(senal.pronostico) / 0.008)
                        let t = (Double(i) + 0.5) / Double(senales.count)
                        let angulo = Double(i) * 2.39996 + giro
                        let y = 1 - 2 * t
                        let ancho = sqrt(max(0, 1 - y * y))
                        let z = sin(angulo) * ancho
                        let punto = CGPoint(x: centro.x + cos(angulo) * ancho * radio * 1.95,
                                             y: centro.y + y * radio + z * 12)
                        let inicio = CGPoint(x: size.width * 0.07, y: 16 + t * (size.height - 32))
                        let fibra = Path { p in
                            p.move(to: inicio)
                            p.addCurve(to: punto,
                                       control1: CGPoint(x: size.width * 0.25, y: inicio.y),
                                       control2: CGPoint(x: centro.x - radio, y: punto.y))
                        }
                        ctx.stroke(fibra, with: .color(tono.opacity(0.14 + fuerza * 0.28)), lineWidth: 0.85)
                        let r = 2 + fuerza * 2 + z * 0.8
                        ctx.fill(Path(ellipseIn: CGRect(x: punto.x - r, y: punto.y - r, width: r * 2, height: r * 2)),
                                 with: .color(tono.opacity(0.65 + fuerza * 0.35)))
                    }
                }
            }
            .frame(height: 200)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel("Mapa de \(senales.count) señales diarias")
            HStack(spacing: 16) {
                Label("Pronóstico positivo", systemImage: "circle.fill").foregroundStyle(menta)
                Label("Pronóstico negativo", systemImage: "circle.fill").foregroundStyle(lavanda)
            }.font(.caption.monospaced())
        }
    }
}
