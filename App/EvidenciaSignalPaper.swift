import Foundation

struct EvidenciaSignalPaper: Encodable {
    struct Agente: Encodable {
        let rol: String
        let observacion: String
        let coincideConModelo: Bool?
    }

    let agentes: [Agente]
    let probabilidadUmbral: Double?
    let veto: String?
    let votos: [VotoPaper]

    static func revisar(senal: Senal, velas: [Vela], precio: Double, umbral: Double,
                        permiteCompra: Bool, motivo: String) -> Self {
        let favoreceCompra = senal.pronostico >= umbral
        let tecnica = IndicadoresMercado(velas)
        let coincide: Bool?
        let observacion: String
        if let media = tecnica.bollinger.map({ ($0.lowerBound + $0.upperBound) / 2 }) {
            let sobreMedia = precio >= media
            coincide = sobreMedia == favoreceCompra
            observacion = sobreMedia ? "Cotización sobre SMA20." : "Cotización bajo SMA20."
        } else {
            coincide = nil
            observacion = "Contexto técnico en abstención por falta de velas."
        }
        let veto = favoreceCompra && !permiteCompra ? motivo : nil
        return Self(agentes: [
            Agente(rol: "Pronóstico", observacion: favoreceCompra ? "El retorno proyectado alcanza el umbral." : "El retorno proyectado queda bajo el umbral.",
                   coincideConModelo: nil),
            Agente(rol: "Análisis técnico", observacion: observacion, coincideConModelo: coincide),
            Agente(rol: "Riesgo", observacion: motivo, coincideConModelo: nil),
        ], probabilidadUmbral: senal.probabilidadUmbral, veto: veto, votos: senal.votos)
    }
}
