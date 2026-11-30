import SwiftUI

struct EstadoSMSPaper: Decodable {
    let enabled: Bool
    let last: String?

    var descripcion: String {
        guard enabled else { return "Desactivadas" }
        switch last {
        case "queued", "sending": return "Activas · alerta en proceso"
        case "accepted": return "Activas · último SMS aceptado por Twilio"
        case "uncertain": return "Activas · último envío sin confirmar"
        case "expired": return "Activas · la última alerta caducó"
        default: return "Activas · esperando compras o ventas del bot"
        }
    }
}

struct AlertasSMSPaper: View {
    @Environment(\.dismiss) private var cerrar
    let activas: Bool
    @State private var destino = ""
    @State private var remitente = ""
    @State private var sid = ""
    @State private var tokenTwilio = ""
    @State private var error: String?
    @State private var mensaje: String?
    @State private var guardando = false

    private struct Configuracion: Encodable {
        let enabled: Bool
        var test: Bool? = nil
        let account_sid: String?
        let auth_token: String?
        let sender: String?
        let recipient: String?
    }

    private struct RespuestaError: Decodable {
        let error: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Alertas SMS de Órbita PAPER").font(.title2.bold())
            Text("Recibe un SMS cuando el bot registre una compra o venta simulada. Twilio necesita tu número y puede cobrar por mensaje.")
                .font(.subheadline).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow { Text("Tu número"); TextField("+52…", text: $destino) }
                GridRow { Text("Número remitente de Twilio"); TextField("+…", text: $remitente) }
                GridRow { Text("Account SID"); TextField("AC…", text: $sid) }
                GridRow { Text("Auth Token"); SecureField("Token de Twilio", text: $tokenTwilio) }
            }.textFieldStyle(.roundedBorder)
            Link("Abrir consola de Twilio", destination: URL(string: "https://console.twilio.com/")!)
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            if let mensaje { Text(mensaje).font(.caption).foregroundStyle(.secondary) }
            HStack {
                if activas {
                    Button("Enviar SMS de prueba") { Task { await guardar(activar: true, prueba: true) } }
                    Button("Desactivar alertas") { Task { await guardar(activar: false) } }
                }
                Spacer()
                Button("Cerrar") { cerrar() }.keyboardShortcut(.cancelAction)
                Button("Activar alertas SMS") { Task { await guardar(activar: true) } }
                    .buttonStyle(.borderedProminent)
                    .disabled([destino, remitente, sid, tokenTwilio].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            }.disabled(guardando)
        }
        .padding(22)
        .frame(width: 530)
    }

    private func guardar(activar: Bool, prueba: Bool = false) async {
        let entorno = ProcessInfo.processInfo.environment
        guard let token = entorno["BRIDGE_TOKEN"],
              let puerto = Int(entorno["BRIDGE_PORT"] ?? "8765"), (1...65535).contains(puerto),
              let url = URL(string: "http://127.0.0.1:\(puerto)/sms/config") else {
            error = "Abre Órbita con Abrir Órbita PAPER.command."
            return
        }
        error = nil
        mensaje = nil
        guardando = true
        defer { guardando = false }
        let datos = Configuracion(enabled: activar, test: prueba ? true : nil,
                                  account_sid: activar && !prueba ? sid : nil,
                                  auth_token: activar && !prueba ? tokenTwilio : nil,
                                  sender: activar && !prueba ? remitente : nil,
                                  recipient: activar && !prueba ? destino : nil)
        do {
            var solicitud = URLRequest(url: url, timeoutInterval: 6)
            solicitud.httpMethod = "POST"
            solicitud.setValue("application/json", forHTTPHeaderField: "Content-Type")
            solicitud.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            solicitud.httpBody = try JSONEncoder().encode(datos)
            let (respuesta, http) = try await URLSession.shared.data(for: solicitud)
            guard (http as? HTTPURLResponse)?.statusCode == 200 else {
                error = (try? JSONDecoder().decode(RespuestaError.self, from: respuesta).error)
                    ?? "El puente no pudo guardar la configuración de SMS."
                return
            }
            if prueba {
                mensaje = "SMS de prueba en cola. Consulta el estado en Seguimiento del puente."
            } else {
                tokenTwilio = ""
                cerrar()
            }
        } catch {
            self.error = "No se pudo comunicar con el puente PAPER."
        }
    }
}
