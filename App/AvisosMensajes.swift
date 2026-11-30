import Foundation

enum AvisosMensajes {
    private struct Destino: Decodable {
        let recipient: String
    }

    static var numeroGuardado: String? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Orbita/sms.json")
        guard let datos = try? Data(contentsOf: url),
              let numero = try? JSONDecoder().decode(Destino.self, from: datos).recipient,
              numero.range(of: #"^\+[1-9][0-9]{7,14}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return numero
    }

    static func enviar(_ texto: String, a numero: String) async -> Bool {
        await Task.detached {
            let proceso = Process()
            proceso.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proceso.arguments = ["-e", """
                on run argv
                    set destinatario to item 1 of argv
                    set aviso to item 2 of argv
                    tell application id "com.apple.MobileSMS"
                        set cuenta to first account whose service type is iMessage and enabled is true
                        send aviso to participant destinatario of cuenta
                    end tell
                end run
                """, numero, texto]
            proceso.standardOutput = FileHandle.nullDevice
            proceso.standardError = FileHandle.nullDevice
            do {
                try proceso.run()
                proceso.waitUntilExit()
                return proceso.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }
}
