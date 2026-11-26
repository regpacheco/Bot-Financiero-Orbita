import AppKit
import SwiftUI

struct PanelPuentePaper: View {
    private struct Estado: Decodable {
        struct Posicion: Decodable {
            let quantity: String
            let cost: String
        }

        struct Valoracion: Decodable {
            let equity: String
            let exposure: String
            let open_pnl: String
        }

        struct Movimiento: Decodable, Identifiable {
            let id: String
            let symbol: String
            let action: String
            let status: String
            let quote: String?
            let fee: String?
            let pnl: String?
            let recorded_at: String?
            let reason: String?
        }

        let mode: String
        let stopped: Bool
        let reason: String
        let pending: Int
        let cash: String?
        let positions: [String: Posicion]
        let recent: [Movimiento]
        let valuation: Valoracion?
        let sms: EstadoSMSPaper?
    }

    @State private var estado: Estado?
    @State private var error: String?
    @State private var configurarSMS = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Puente Python · PAPER").font(.headline)
            if let estado {
                LabeledContent("Estado", value: estado.stopped ? "Detenido · \(estado.reason)" : "Conectado")
                if let sms = estado.sms {
                    HStack {
                        Text("Alertas SMS · \(sms.descripcion)").font(.caption)
                        Spacer()
                        Button("Configurar alertas SMS", systemImage: "message") { configurarSMS = true }
                    }
                }
                if let saldo = estado.cash { LabeledContent("Saldo virtual del puente local", value: dinero(saldo) + " USDT") }
                if let valoracion = estado.valuation {
                    LabeledContent("Patrimonio PAPER estimado", value: dinero(valoracion.equity) + " USDT")
                    LabeledContent("Exposición PAPER", value: dinero(valoracion.exposure) + " USDT")
                    LabeledContent("Resultado en posiciones abiertas", value: dinero(valoracion.open_pnl) + " USDT")
                } else {
                    Text("Esperando una valoración PAPER reciente.").font(.caption).foregroundStyle(.secondary)
                }
                if estado.pending > 0 { LabeledContent("Órdenes pendientes", value: String(estado.pending)) }
                ForEach(estado.positions.keys.sorted(), id: \.self) { par in
                    if let posicion = estado.positions[par] {
                        LabeledContent("Posición · \(par)", value: "\(dinero(posicion.quantity)) · Costo \(dinero(posicion.cost)) USDT")
                    }
                }
                if estado.recent.isEmpty {
                    Text("Aún no hay señales registradas. Las compras y ventas nuevas aparecerán aquí.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(estado.recent) { movimiento in
                    VStack(alignment: .leading, spacing: 3) {
                        LabeledContent("\(accion(movimiento.action)) · \(movimiento.symbol)", value: estadoTexto(movimiento.status))
                        if let fecha = movimiento.recorded_at,
                           let instante = ISO8601DateFormatter().date(from: fecha) {
                            Text(instante.formatted(date: .abbreviated, time: .standard))
                        }
                        if let motivo = movimiento.reason { Text(motivo).foregroundStyle(.secondary) }
                        if let total = movimiento.quote, let comision = movimiento.fee {
                            Text("Importe \(dinero(total)) USDT · Comisión \(dinero(comision)) USDT")
                            if movimiento.action == "SELL", let pnl = movimiento.pnl {
                                Text("Resultado realizado: \(dinero(pnl)) USDT")
                            }
                        }
                    }.font(.caption)
                    Divider()
                }
            } else {
                Text(error ?? "Conectando con el puente local…")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $configurarSMS) {
            AlertasSMSPaper(activas: estado?.sms?.enabled == true)
        }
        .task {
            ProcesoPuentePaper.compartido.iniciar()
            while !Task.isCancelled {
                await actualizar()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func actualizar() async {
        let entorno = ProcessInfo.processInfo.environment
        guard let token = entorno["BRIDGE_TOKEN"],
              let puerto = Int(entorno["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(puerto),
              let url = URL(string: "http://127.0.0.1:\(puerto)/health") else {
            error = "Abre Órbita con el lanzador Abrir Órbita PAPER.command."
            return
        }
        var solicitud = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        solicitud.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (datos, respuesta) = try await URLSession.shared.data(for: solicitud)
            guard (respuesta as? HTTPURLResponse)?.statusCode == 200 else {
                throw ErrorProyecto.datos("El puente local rechazó la consulta.")
            }
            let recibido = try JSONDecoder().decode(Estado.self, from: datos)
            guard recibido.mode == "paper" else {
                throw ErrorProyecto.datos("Esta terminal no está conectada a un puente PAPER.")
            }
            estado = recibido
            error = nil
        } catch {
            estado = nil
            self.error = "No se pudo consultar el puente PAPER local."
        }
    }

    private func dinero(_ valor: String) -> String {
        Decimal(string: valor, locale: Locale(identifier: "en_US_POSIX"))?
            .formatted(.number.precision(.fractionLength(0...8))) ?? valor
    }

    private func accion(_ valor: String) -> String {
        switch valor {
        case "BUY": "Compra"
        case "SELL": "Venta"
        default: "Mantener"
        }
    }

    private func estadoTexto(_ valor: String) -> String {
        switch valor {
        case "filled": "Ejecutada"
        case "partial": "Parcial · remanente cancelado"
        case "ignored": "Omitida"
        case "blocked": "Bloqueada por riesgo"
        case "pending": "Pendiente"
        case "unfilled": "Sin ejecución"
        default: valor
        }
    }
}


@MainActor
final class ProcesoPuentePaper {
    static let compartido = ProcesoPuentePaper()
    private var proceso: Process?

    func iniciar() {
        guard proceso == nil,
              let lanzador = ProcessInfo.processInfo.environment["ORBITA_PAPER_LAUNCHER"] else { return }
        let script = URL(fileURLWithPath: lanzador)
        let salida = script.deletingLastPathComponent().appendingPathComponent("bridge/.runtime/paper.log")
        let proceso = Process()
        proceso.executableURL = URL(fileURLWithPath: "/bin/sh")
        proceso.arguments = [script.path, "--solo-servidor"]
        if !FileManager.default.fileExists(atPath: salida.path) {
            FileManager.default.createFile(atPath: salida.path, contents: nil)
        }
        if let archivo = try? FileHandle(forWritingTo: salida) {
            _ = try? archivo.seekToEnd()
            proceso.standardOutput = archivo
            proceso.standardError = archivo
        } else {
            proceso.standardOutput = FileHandle.nullDevice
            proceso.standardError = FileHandle.nullDevice
        }
        do {
            try proceso.run()
        } catch {
            return
        }
        self.proceso = proceso
    }

    func detener() {
        if let proceso, proceso.isRunning { proceso.terminate() }
        proceso = nil
    }
}
