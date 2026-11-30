import Charts
import SwiftUI

struct PanelModeloAcademico: View {
    private struct Respuesta: Decodable {
        struct Pronostico: Decodable {
            let symbol: String
            let target_open_ms: Double
            let forecast: Double
            let architecture: String
            let training_epochs: Int?
            let training_source: String?
            let input_returns: [Double]?
            let hidden_states: [[Double]]?
            let validation: Validacion?
        }
        struct Validacion: Decodable {
            let start: String
            let end: String
            let samples: Int
            let training_samples: Int
            let mae: Double
            let rmse: Double
            let zero_rmse: Double
        }
        struct Propuesta: Decodable {
            let action: String
            let reason: String
        }
        let forecast: Pronostico
        let proposal: Propuesta
    }

    private struct Ciclo: Decodable {
        let status: String
        let duplicate: Bool
        let forecast: Respuesta.Pronostico?
        let proposal: Respuesta.Propuesta?
    }

    private struct Control: Decodable {
        let academic_schedule: String
    }

    private struct Mensaje: Decodable {
        let error: String
    }

    @State private var pronostico: Respuesta.Pronostico?
    @State private var propuesta: Respuesta.Propuesta?
    @State private var aviso: String?
    @State private var estadoPrograma: String?
    @State private var cargando = false
    private let perfilAcademico = ProcessInfo.processInfo.environment["ORBITA_ACADEMIC_PAPER"] == "1"

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Modelo de Colab y Ollama").font(.headline)
                Spacer()
                if cargando { ProgressView().controlSize(.small) }
                Button("Ver pronóstico") { Task { await consultar(ollama: false) } }
                Button("Consultar Ollama") { Task { await consultar(ollama: true) } }
                if perfilAcademico {
                    Button("Ejecutar ciclo PAPER") { Task { await consultar(ollama: true, ejecutar: true) } }
                }
            }
            .disabled(cargando)
            if perfilAcademico {
                HStack {
                    Text("Ciclo diario · \(estadoPrograma ?? "Consultando")")
                    Spacer()
                    Button("Iniciar") { Task { await controlar("start") } }
                    Button("Pausar") { Task { await controlar("pause") } }
                    Button("Detener") { Task { await controlar("stop") } }
                }
                .disabled(cargando)
            }
            HStack(spacing: 10) {
                Text("LSTM · CAPÍTULO 9").foregroundStyle(.secondary)
                Spacer()
                Text("1,000–1,200 épocas").fontWeight(.semibold)
                Text("Objetivo de entrenamiento").foregroundStyle(.secondary)
            }
            .padding(8)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            if let epocas = pronostico?.training_epochs {
                Text("Épocas completadas · \(epocas.formatted())").fontWeight(.semibold)
            } else {
                Text("Épocas completadas · Sin verificar").foregroundStyle(.secondary)
            }
            if let pronostico {
                if let origen = pronostico.training_source {
                    Text(origen).foregroundStyle(.secondary)
                }
                let fecha = Date(timeIntervalSince1970: pronostico.target_open_ms / 1000)
                Text("\(pronostico.symbol) · \(pronostico.architecture) · \(pronostico.forecast.formatted(.percent.precision(.fractionLength(3))))")
                    .fontWeight(.semibold)
                Text("Vela objetivo · \(fecha.formatted(.iso8601.year().month().day().dateSeparator(.dash))) UTC")
                    .foregroundStyle(.secondary)
            }
            if let pronostico, let retornos = pronostico.input_returns, retornos.count == 20 {
                diagnostico(pronostico, retornos: retornos)
            }
            if let propuesta {
                Text("\(propuesta.action) · Propuesta PAPER").fontWeight(.semibold)
                Text(propuesta.reason)
            }
            if let aviso {
                Text(aviso).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .task {
            if perfilAcademico { await controlar(nil) }
            await consultar(ollama: false)
        }
    }

    private func diagnostico(_ dato: Respuesta.Pronostico, retornos: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Entradas de la LSTM").font(.headline)
                Spacer()
                Text("Tensor 1 × 20 × 1").monospaced()
            }
            Text("20 rendimientos diarios de BTC/USDT, del más antiguo al más reciente.")
                .foregroundStyle(.secondary)
            Chart {
                RuleMark(y: .value("Sin cambio", 0.0)).foregroundStyle(.secondary.opacity(0.5))
                ForEach(retornos.indices, id: \.self) { i in
                    BarMark(x: .value("Vela", i + 1), y: .value("Rendimiento", retornos[i]))
                        .foregroundStyle(retornos[i] >= 0 ? Color.mint : Color.orange)
                }
            }
            .chartYAxis {
                AxisMarks { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        if let valor = mark.as(Double.self) { Text(valor.formatted(.percent.precision(.fractionLength(1)))) }
                    }
                }
            }
            .frame(height: 92)
            if let estados = dato.hidden_states,
               let unidades = estados.first?.count, unidades > 0,
               estados.count == retornos.count, estados.allSatisfy({ $0.count == unidades }) {
                mapaActivaciones(estados, unidades: unidades)
            }
            if let va = dato.validation {
                Divider()
                Text("Validación temporal").font(.headline)
                Text("\(va.training_samples.formatted()) ejemplos de entrenamiento · \(va.samples.formatted()) de validación")
                Text("\(va.start) al \(va.end) · UTC").foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Text("MAE LSTM \(porcentaje(va.mae))")
                    Text("RMSE LSTM \(porcentaje(va.rmse))")
                    Text("RMSE retorno cero \(porcentaje(va.zero_rmse))")
                }
                .monospacedDigit()
                Text(va.rmse > va.zero_rmse
                     ? "La LSTM tuvo más error que el retorno cero en validación. Prueba final pendiente."
                     : "La LSTM tuvo un error igual o menor al retorno cero en validación. Prueba final pendiente.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
    }

    private func mapaActivaciones(_ estados: [[Double]], unidades: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Estado interno de la LSTM").font(.headline)
            Text("\(unidades) unidades · una fila por unidad y una columna por vela")
                .foregroundStyle(.secondary)
            Canvas { context, size in
                let ancho = size.width / Double(estados.count)
                let alto = size.height / Double(unidades)
                for (paso, valores) in estados.enumerated() {
                    for (unidad, valor) in valores.enumerated() {
                        let tono = valor < 0 ? Color.orange : Color.mint
                        let rect = CGRect(x: Double(paso) * ancho, y: Double(unidad) * alto,
                                          width: max(0, ancho - 1), height: max(0, alto - 1))
                        context.fill(Path(rect), with: .color(tono.opacity(0.12 + 0.88 * min(1, abs(valor)))))
                    }
                }
            }
            .frame(height: 150)
            .accessibilityLabel("Mapa de las activaciones reales de \(unidades) unidades en \(estados.count) velas")
            HStack {
                Label("Negativo", systemImage: "square.fill").foregroundStyle(.orange)
                Label("Positivo", systemImage: "square.fill").foregroundStyle(.mint)
                Spacer()
                Text("Vela 1 → \(estados.count) → Pronóstico").foregroundStyle(.secondary)
            }
            Text("La última columna pasa a la capa de salida y produce el pronóstico mostrado arriba.")
                .foregroundStyle(.secondary)
        }
    }

    private func porcentaje(_ valor: Double) -> String {
        valor.formatted(.percent.precision(.fractionLength(2)))
    }

    private func controlar(_ accion: String?) async {
        guard !cargando else { return }
        let entorno = ProcessInfo.processInfo.environment
        guard let token = entorno["BRIDGE_TOKEN"],
              let puerto = Int(entorno["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(puerto),
              let url = URL(string: "http://127.0.0.1:\(puerto)" + (accion == nil ? "/health" : "/academic/control")) else { return }
        cargando = true
        defer { cargando = false }
        do {
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let accion {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["action": accion])
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                estadoPrograma = "Sin conexión"
                return
            }
            let resultado = try JSONDecoder().decode(Control.self, from: data)
            let estados = ["running": "En marcha", "paused": "Pausado", "stopped": "Detenido"]
            estadoPrograma = estados[resultado.academic_schedule]
        } catch {
            estadoPrograma = "Sin conexión"
        }
    }

    private func consultar(ollama: Bool, ejecutar: Bool = false) async {
        guard !cargando else { return }
        cargando = true
        aviso = nil
        propuesta = nil
        if !ollama { pronostico = nil }
        defer { cargando = false }

        let entorno = ProcessInfo.processInfo.environment
        let ruta = ejecutar ? "cycle" : ollama ? "proposal" : "forecast"
        guard let token = entorno["BRIDGE_TOKEN"],
              let puerto = Int(entorno["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(puerto),
              let url = URL(string: "http://127.0.0.1:\(puerto)/academic/\(ruta)") else {
            aviso = "Abre Órbita PAPER para conectar el puente local."
            return
        }

        do {
            var request = URLRequest(url: url, timeoutInterval: 50)
            if ejecutar { request.httpMethod = "POST" }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            let decoder = JSONDecoder()
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                aviso = (try? decoder.decode(Mensaje.self, from: data))?.error
                    ?? "El puente no pudo completar la consulta."
                return
            }
            if ejecutar {
                let ciclo = try decoder.decode(Ciclo.self, from: data)
                pronostico = ciclo.forecast ?? pronostico
                propuesta = ciclo.proposal
                let estados = ["filled": "Ejecutada", "partial": "Ejecución parcial",
                               "ignored": "Sin operación", "pending": "Pendiente",
                               "blocked": "Bloqueada por riesgo"]
                aviso = ciclo.duplicate ? "Esta vela ya tiene una decisión registrada."
                    : "Ciclo PAPER · \(estados[ciclo.status] ?? ciclo.status)"
            } else if ollama {
                let respuesta = try decoder.decode(Respuesta.self, from: data)
                pronostico = respuesta.forecast
                propuesta = respuesta.proposal
            } else {
                pronostico = try decoder.decode(Respuesta.Pronostico.self, from: data)
            }
        } catch {
            if !Task.isCancelled { aviso = "El puente local no respondió con datos válidos. Vuelve a intentar." }
        }
    }
}
