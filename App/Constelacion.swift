import SwiftUI

struct Estrella: Identifiable {
    let id: String
    let nombre: String
    let x: Double
    let y: Double
    let color: Color
}

struct Constelacion: View {
    let estrellas: [Estrella]
    let enlaces: [(String, String)]
    @Binding var seleccion: String
    var conNucleo = false
    static let idNucleo = "núcleo"
    @State private var bajoCursor: String?

    private var nucleo: Estrella {
        Estrella(id: Self.idNucleo, nombre: "", x: 0.5, y: 0.5, color: .white)
    }

    private var rutaSeleccionada: Set<String> {
        var ruta: Set<String> = [seleccion]
        var actual = seleccion
        while let anterior = enlaces.first(where: { $0.1 == actual })?.0,
              ruta.insert(anterior).inserted {
            actual = anterior
        }
        return ruta
    }
    @State private var pulso = false
    @State private var giroManual: Bool?
    private var gira: Bool { giroManual ?? !reducirMovimiento }
    @State private var azimut = 0.0
    @State private var altura = 0.0
    @State private var zoom = 1.0
    @GestureState private var arrastre: CGSize = .zero

    private func proyectar(_ estrella: Estrella, en size: CGSize) -> (punto: CGPoint, profundidad: Double) {
        let a = azimut + arrastre.width * 0.009
        let b = altura - arrastre.height * 0.009
        let x = (estrella.x - 0.5) * 2
        let y = (estrella.y - 0.5) * 2
        let fase = estrella.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
        let z = conNucleo ? sin(Double(fase)) * hypot(x, y) * 0.22 : sin(Double(fase)) * 0.39
        let rx = x * cos(a) + z * sin(a)
        let rz = -x * sin(a) + z * cos(a)
        let ry = y * cos(b) - rz * sin(b)
        let profundidad = y * sin(b) + rz * cos(b)
        let escala = zoom / (1 - profundidad * 0.22)
        let radio = min(size.width * 0.46, size.height * 1.15)
        return (CGPoint(x: size.width / 2 + rx * radio * escala,
                        y: size.height / 2 + ry * size.height * 0.46 * escala), profundidad)
    }
    @Environment(\.accessibilityReduceMotion) private var reducirMovimiento

    var body: some View {
        GeometryReader { espacio in
            let size = espacio.size
            let ruta = conNucleo ? rutaSeleccionada : []
            let nodos = Dictionary(uniqueKeysWithValues: (conNucleo ? estrellas + [nucleo] : estrellas).map { ($0.id, $0) })
            ZStack {
                Color(red: 0.019, green: 0.023, blue: 0.064)
                RadialGradient(colors: [Color.indigo.opacity(0.55), .clear], center: .init(x: 0.32, y: 0.42), startRadius: 0, endRadius: 365)
                RadialGradient(colors: [Color.teal.opacity(0.21), .clear], center: .init(x: 0.82, y: 0.66), startRadius: 0, endRadius: 235)
                if conNucleo {
                    RadialGradient(colors: [.white.opacity(0.22), .cyan.opacity(0.15), .indigo.opacity(0.12), .clear],
                                   center: .center, startRadius: 0, endRadius: 210)
                }
                Canvas { ctx, size in
                    for i in 0..<230 {
                        let x = Double((i * 1373 + 29) % 1009) / 1009 * size.width
                        let y = Double((i * i * 79 + i * 227 + 7) % 997) / 997 * size.height
                        let r = i.isMultiple(of: 19) ? 2.6 : 1.25
                        let opacity = i.isMultiple(of: 19) ? 0.74 : 0.25
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(opacity)))
                    }
                    for factor in conNucleo ? [0.24, 0.46, 0.68, 0.88] : [0.34, 0.55, 0.79] {
                        let w = size.width * factor
                        let h = size.height * factor
                        ctx.stroke(Path(ellipseIn: CGRect(x: (size.width-w)/2, y: (size.height-h)/2, width: w, height: h)), with: .color(.white.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 6]))
                    }
                    for (a, b) in enlaces {
                        guard let inicio = nodos[a], let fin = nodos[b] else { continue }
                        var linea = Path()
                        linea.move(to: proyectar(inicio, en: size).punto)
                        linea.addLine(to: proyectar(fin, en: size).punto)
                        let activa = conNucleo ? ruta.contains(a) && ruta.contains(b) : seleccion == a || seleccion == b
                        let color = conNucleo ? fin.color : inicio.color
                        if activa && conNucleo {
                            ctx.stroke(linea, with: .color(color.opacity(0.13)), lineWidth: 6)
                        }
                        ctx.stroke(linea, with: .color(color.opacity(activa ? 0.90 : 0.31)), lineWidth: activa ? 1.7 : 0.9)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                if conNucleo {
                    ZStack {
                        Circle().strokeBorder(.cyan.opacity(0.24)).frame(width: 48, height: 48)
                        Circle().strokeBorder(.white.opacity(0.36)).frame(width: 29, height: 29)
                        Image(systemName: "sparkle").font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.white).shadow(color: .cyan, radius: 13)
                    }
                    .position(proyectar(nucleo, en: size).punto)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                ForEach(estrellas) { estrella in
                    let activa = seleccion == estrella.id
                    let punto = proyectar(estrella, en: size)
                    Button {
                        seleccion = estrella.id
                    } label: {
                        VStack(spacing: 3) {
                            ZStack {
                                if activa {
                                    Circle().strokeBorder(estrella.color.opacity(pulso ? 0.23 : 0.8), lineWidth: 1)
                                        .frame(width: 24, height: 24)
                                        .scaleEffect(pulso ? 1.22 : 0.85)
                                }
                                Image(systemName: activa ? "sparkle" : "circle.fill")
                                    .font(.system(size: activa ? 16 : 7, weight: .semibold))
                                    .foregroundStyle(activa ? .white : estrella.color)
                                    .shadow(color: estrella.color, radius: activa ? 10 : 5)
                            }
                            .frame(height: 22)
                            Text(estrella.nombre)
                                .font(.system(size: 10, weight: activa ? .bold : .medium, design: .monospaced))
                                .foregroundStyle(activa ? .white : Color(red: 0.76, green: 0.82, blue: 0.95))
                                .lineLimit(1)
                                .opacity(!conNucleo || activa || bajoCursor == estrella.id ? 1 : 0)
                        }
                        .frame(minWidth: conNucleo ? 26 : 42, minHeight: conNucleo ? 31 : 42)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(estrella.nombre)
                    .onHover { entra in
                        if entra { bajoCursor = estrella.id }
                        else if bajoCursor == estrella.id { bajoCursor = nil }
                    }
                    .accessibilityAddTraits(activa ? .isSelected : [])
                    .scaleEffect(1 + punto.profundidad * 0.18)
                    .opacity(activa ? 1 : min(1, 0.8 + punto.profundidad * 0.22))
                    .position(x: punto.punto.x, y: punto.punto.y + 7)
                    .zIndex(activa ? 4 : 2 + punto.profundidad)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 6)
                .updating($arrastre) { value, estado, _ in estado = value.translation }
                .onEnded { value in
                    azimut += value.translation.width * 0.009
                    altura -= value.translation.height * 0.009
                })
        }
        .clipShape(.rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)))
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 10) {
                Text("Arrastra para girar").font(.caption).foregroundStyle(.secondary)
                Button("Alejar", systemImage: "minus.magnifyingglass") { zoom = max(0.65, zoom - 0.1) }.labelStyle(.iconOnly)
                Button("Acercar", systemImage: "plus.magnifyingglass") { zoom = min(1.65, zoom + 0.1) }.labelStyle(.iconOnly)
                Button(gira ? "Pausar giro" : "Girar", systemImage: gira ? "pause.fill" : "play.fill") { giroManual = !gira }
                Button("Restablecer vista", systemImage: "arrow.counterclockwise") {
                    azimut = 0
                    altura = 0
                    zoom = 1
                }.labelStyle(.iconOnly)
            }
            .controlSize(.small)
            .padding(8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding(10)
        }
        .task(id: gira) {
            guard gira else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                if arrastre == .zero { azimut += 0.009 }
            }
        }
        .onAppear {
            if !reducirMovimiento {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) { pulso = true }
            }
        }
    }
}
