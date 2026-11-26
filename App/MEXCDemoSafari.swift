import ApplicationServices
import AppKit
import SwiftUI

struct SaldoMEXCDemoEnCartera: View {
    @State private var sincronizando = false
    @State private var lectura: SaldoDemoSafari?
    @State private var mensaje = "Conecta la pestaña de MEXC Demo que ya tienes abierta en Safari."

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let lectura {
                LabeledContent("Saldo de MEXC Demo", value: lectura.saldo)
                if let margen = lectura.margen {
                    LabeledContent("Margen disponible en MEXC Demo", value: margen)
                }
            }
            Text(mensaje).font(.caption).foregroundStyle(.secondary)
            if !sincronizando {
                Button("Leer saldo de MEXC Demo desde Safari", action: conectar)
            }
        }
        .task {
            if AXIsProcessTrusted() { sincronizando = true }
        }
        .task(id: sincronizando) {
            guard sincronizando else { return }
            while !Task.isCancelled {
                let resultado = await Task.detached(priority: .utility) { SaldoDemoSafari.leer() }.value
                guard !Task.isCancelled else { return }
                lectura = resultado
                mensaje = resultado == nil
                    ? "Selecciona la pestaña oficial de MEXC Demo en Safari e inicia sesión."
                    : "Saldo leído de Safari a las \(Date.now.formatted(date: .omitted, time: .standard))."
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func conectar() {
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
            mensaje = "Autoriza a esta versión de Órbita en Ajustes del Sistema → Accesibilidad y vuelve a pulsar el botón."
            return
        }
        sincronizando = true
    }
}

struct MEXCDemoSafari: View {
    @State private var lectura: SaldoDemoSafari?
    @State private var estado = "Abre MEXC Demo en Safari y selecciona Order & Trade History."
    @State private var leyendo = false
    @State private var estadoOrden: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Link("Abrir MEXC Demo en Safari", destination: MEXCDemoWeb.inicio)
                Button("Leer desde Safari", action: iniciarLectura)
                if leyendo {
                    Button("Detener actualización") { leyendo = false }
                }
            }
            if let lectura {
                Text("Saldo demo: \(lectura.saldo)")
                if let margen = lectura.margen {
                    Text("Margen disponible: \(margen)")
                }
                if let historial = lectura.historial {
                    ScrollView {
                        Text(historial).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                }
            }
            Text(estado).font(.caption).foregroundStyle(.secondary)

        }
        .task(id: leyendo) {
            guard leyendo else { return }
            while !Task.isCancelled {
                let resultado = await Task.detached(priority: .utility) {
                    SaldoDemoSafari.leer()
                }.value
                guard !Task.isCancelled else { return }
                lectura = resultado
                estado = resultado.map {
                    $0.historial == nil
                        ? "Selecciona Order & Trade History en Safari para leer la pestaña visible."
                        : "Actualizado desde Safari a las \(Date.now.formatted(date: .omitted, time: .standard))."
                } ?? "Selecciona la pestaña de MEXC Demo e inicia sesión en Safari."
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func iniciarLectura() {
        let opciones = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opciones) else {
            estado = "Da permiso de Accesibilidad a Órbita en Ajustes del Sistema. Luego pulsa Leer desde Safari."
            return
        }
        leyendo = true
    }
}

struct SaldoDemoSafari: Sendable {
    let saldo: String
    let margen: String?
    let historial: String?

    static func leer() -> Self? {
        guard let pagina = paginaDemoActiva() else { return nil }

        let contenido = Array(elementos(en: pagina).prefix(2500))
        let textos: [String] = contenido.compactMap {
            guard rol($0) == kAXStaticTextRole else { return nil }
            return atributo($0, kAXValueAttribute) ?? atributo($0, kAXTitleAttribute)
        }
        guard let saldo = importe("Wallet Balance", en: textos) else { return nil }
        let margen = importe("Available Margin", en: textos)
        let historial = leerHistorial(en: contenido)
        return Self(saldo: saldo, margen: margen, historial: historial)
    }

    static func paginaDemoActiva() -> AXUIElement? {
        guard let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first else {
            return nil
        }
        let app = AXUIElementCreateApplication(safari.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let ventana: AXUIElement = atributo(app, kAXFocusedWindowAttribute),
              let pagina = buscarPagina(en: ventana) else { return nil }
        return pagina

    }

    private static func buscarPagina(en ventana: AXUIElement) -> AXUIElement? {
        for elemento in elementos(en: ventana, omitirContenidoWeb: true).prefix(500) {
            guard rol(elemento) == "AXWebArea",
                  let referencia: URL = atributo(elemento, kAXURLAttribute),
                  referencia.scheme == "https", referencia.host == "futures.testnet.mexc.com",
                  referencia.path.hasPrefix("/futures/") else { continue }
            return elemento
        }
        return nil
    }

    private static func importe(_ etiqueta: String, en textos: [String]) -> String? {
        guard let indice = textos.firstIndex(of: etiqueta) else { return nil }
        return textos.dropFirst(indice + 1).prefix(3).first {
            $0.range(of: #"^[\s\u200E]*[\d,.]+\s+USDT$"#, options: .regularExpression) != nil
        }
    }

    private static func leerHistorial(en contenido: [AXUIElement]) -> String? {
        guard let inicio = contenido.firstIndex(where: {
            texto($0) == "Order & Trade History"
        }) else { return nil }

        let seccion = contenido.dropFirst(inicio + 1).prefix(300)
            .prefix { texto($0) != "Chart" && texto($0) != "Order Book" }
        guard let tabla = seccion.first(where: { rol($0) == kAXTableRole }) else { return nil }
        let celdas = elementos(en: tabla).prefix(500).filter { rol($0) == kAXCellRole }
        let valores = celdas.compactMap(texto)
        if valores.contains("No data") { return "Sin registros en el historial visible." }
        return lineasHistorial(tabla)
    }

    static func texto(_ elemento: AXUIElement) -> String? {
        for clave in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
            if let valor: String = atributo(elemento, clave), !valor.isEmpty { return valor }
        }
        return nil
    }

    private static func lineasHistorial(_ tabla: AXUIElement) -> String? {
        let filas: [AXUIElement] = atributo(tabla, kAXRowsAttribute) ?? []
        let lineas = filas.prefix(25).compactMap { fila -> String? in
            let celdas: [AXUIElement] = atributo(fila, kAXChildrenAttribute) ?? []
            let valores = celdas.flatMap { celda -> [String] in
                if let valor = texto(celda) { return [valor] }
                return elementos(en: celda).dropFirst().prefix(20).compactMap(texto)
            }
            return valores.isEmpty ? nil : valores.joined(separator: " · ")
        }
        return lineas.isEmpty ? nil : lineas.joined(separator: "\n")
    }

    static func rol(_ elemento: AXUIElement) -> String? {
        atributo(elemento, kAXRoleAttribute)
    }

    static func elementos(en raiz: AXUIElement, omitirContenidoWeb: Bool = false) -> AnySequence<AXUIElement> {
        AnySequence {
            var pendientes = [raiz]
            return AnyIterator<AXUIElement> {
                guard let elemento = pendientes.popLast() else { return nil }
                if !omitirContenidoWeb || rol(elemento) != "AXWebArea" {
                    let hijos: [AXUIElement] = atributo(elemento, kAXChildrenAttribute) ?? []
                    pendientes.append(contentsOf: hijos.reversed())
                }
                return elemento
            }
        }
    }

    static func atributo<T>(_ elemento: AXUIElement, _ nombre: String) -> T? {
        var valor: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elemento, nombre as CFString, &valor) == .success else {
            return nil
        }
        return valor as? T
    }
}
