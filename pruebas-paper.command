#!/bin/sh
set -eu
cd "$(dirname "$0")"
for argumento do
    if [ "$argumento" = "--evaluar-reserva" ]; then shasum -a 256 -c evidencia/codigo-congelado.sha256; fi
done
temporal=$(mktemp -d)
trap 'rm -rf "$temporal"' EXIT
cat > "$temporal/Pruebas.swift" <<'SWIFT'
import CryptoKit
import Foundation

@main struct Pruebas {
    static func main() async throws {
        let hoy = Modelo.inicioDiaUTC()
        let senal = Senal(par: "BTCUSDT", precio: 100, pronostico: 0.02)
        var cartera = Cartera()
        let apertura = try cartera.ejecutarBot(jornada: hoy, senales: [senal], precios: ["BTCUSDT": 100],
                                               umbral: 0.004, limite: 2, fechaEjecucion: hoy)
        precondition(apertura.aperturas == 1)
        let posicion = cartera.posiciones[0]
        precondition(posicion.plan.stopLoss == 98 && posicion.plan.takeProfit == 104)
        precondition(posicion.plan.riesgoNeto <= Modelo.capitalInicial * 0.005)
        precondition(Cartera.Plan.recompensaFraccional > Cartera.Plan.perdidaFraccional)
        let cierre = try cartera.ejecutarBot(jornada: hoy, senales: [senal], precios: ["BTCUSDT": 97],
                                             umbral: 0.004, limite: 2, fechaEjecucion: hoy.addingTimeInterval(10))
        precondition(cierre.cierres == 1 && cierre.aperturas == 0)
        precondition(cartera.cerradas.first?.motivo == "Stop loss PAPER")
        cartera.bloqueo = "Manual"
        let reincidente = try cartera.ejecutarBot(jornada: hoy.addingTimeInterval(86400), senales: [senal],
            precios: ["BTCUSDT": 102], umbral: 0.004, limite: 2)
        precondition(reincidente.aperturas == 0)
        cartera.rearmarRiesgo()
        precondition(cartera.bloqueo == nil)
        let legado = try JSONDecoder().decode(Cartera.self, from: Data(#"{"saldo":50000,"posiciones":[],"cerradas":[]}"#.utf8))
        precondition(legado.saldo == 50_000 && legado.control == nil)
        let m = MetricasPaper(cierres: [10,-5], curva: [])
        precondition(m.factor == 2 && m.acierto == 0.5 && m.expectativa == 2.5 && m.wilson!.contains(0.5))
        precondition(IndicadoresMercado.rsiWilder((1...20).map(Double.init)) == 100)
        precondition(IndicadoresMercado.rsiWilder(Array(repeating: 10, count: 20)) == 50)
        precondition(IndicadoresMercado.ema([1, 2, 3, 4], periodos: 3) == 3)
        let constante = Vela(inicio: 0, apertura: 20, cierre: 20, volumen: 10, maximo: 22, minimo: 18)
        let i = IndicadoresMercado(Array(repeating: constante, count: 30))
        precondition(i.vwap == 20 && i.macd == 0 && i.bollinger == 20...20)
        let planATR = Cartera.Plan(entrada: 100, presupuesto: 250, fecha: hoy, atr: 2)
        precondition(abs(planATR.stopLoss - 97) < 1e-10 && abs(planATR.takeProfit - 107.5) < 1e-10)
        precondition(Cartera.fraccionKelly(Array(repeating: 0.02, count: 29)) == nil)
        let mixto = Array(repeating: 0.04, count: 24) + Array(repeating: -0.02, count: 6)
        precondition(Cartera.fraccionKelly(mixto).map { $0 > 0 && $0 <= 0.5 } == true)
        let adverso = Array(repeating: 0.02, count: 10) + Array(repeating: -0.04, count: 20)
        precondition(Cartera.fraccionKelly(adverso) == 0)
        let calibrador = CalibradorPaper([(-1, false), (-0.5, false), (0.5, true), (1, true)])
        precondition(calibrador.predecir(-1) < calibrador.predecir(1))
        let calibracion = calibrador.evaluar([(-1, false), (1, true)])
        precondition(calibracion.brier < 0.25 && calibracion.puntos.count == 2)
        let opciones = CommandLine.arguments
        let mercado = try await opciones.contains("--mexc") ? Mercado.descargar() : Mercado.ejemplo()
        if let indice = opciones.firstIndex(of: "--evaluar-reserva"), opciones.count > indice + 2 {
            guard opciones.contains("--mexc") else { throw ErrorProyecto.datos("La prueba final requiere --mexc.") }
            let origen = URL(fileURLWithPath: opciones[indice + 1])
            let salida = URL(fileURLWithPath: opciones[indice + 2])
            let guardado = try Data(contentsOf: origen)
            let sello = try String(contentsOf: origen.appendingPathExtension("sha256"), encoding: .utf8)
            guard hash(guardado) == sello.trimmingCharacters(in: .whitespacesAndNewlines) else {
                throw ErrorProyecto.datos("El sello del modelo congelado no coincide.")
            }
            let candidato = try JSONDecoder().decode(EvaluacionCongeladaPaper.self, from: guardado)
            let reporte = try candidato.validar(futuro: mercado)
            try encoder().encode(reporte).write(to: salida, options: [.withoutOverwriting])
            print("Prueba final guardada en \(salida.path)")
            return
        }
        let evaluacion = try Modelo.evaluar(mercado)
        if let indice = opciones.firstIndex(of: "--congelar"), opciones.count > indice + 1 {
            guard opciones.contains("--mexc") else { throw ErrorProyecto.datos("Congela con --mexc.") }
            let salida = URL(fileURLWithPath: opciones[indice + 1])
            let bytes = try encoder().encode(evaluacion.congelable)
            try bytes.write(to: salida, options: [.withoutOverwriting])
            try Data((hash(bytes) + "\n").utf8).write(to: salida.appendingPathExtension("sha256"), options: [.withoutOverwriting])
            print("Modelo congelado: \(salida.path) · SHA-256 \(hash(bytes))")
        }
        var revision = RevisionPronosticos()
        try revision.revisar(mercado: mercado, evaluacion: evaluacion)
        precondition(evaluacion.senales.allSatisfy { senal in
            senal.votos.count == 4 && abs(senal.votos.map(\.peso).reduce(0,+) - 1) < 1e-10
                && senal.votos.allSatisfy { $0.peso >= CoordinadorPaper.piso }
        })
        if !opciones.contains("--mexc") {
            do {
                _ = try evaluacion.congelable.validar(futuro: mercado)
                preconditionFailure("La reserva no acepta datos usados al congelar")
            } catch {}
            let reserva = try evaluacion.congelable.validar(futuro: Mercado.ejemplo(paso: 14))
            precondition(reserva.ejemplos == 14 * mercado.count)
        }
        let b = evaluacion.simulacionPaper.referencias
        print("Datos: \(mercado.count) pares × \(mercado.values.first?.count ?? 0) velas")
        print("RMSE: modelo=\(evaluacion.rmse), cero=\(evaluacion.rmseCero), lineal=\(evaluacion.rmseLineal)")
        print("Retornos netos simulados: modelo=\(b.modelo), mantener=\(b.mantener), azar=\(b.azar), SMA20=\(b.sma20)")
        print("Brier=\(evaluacion.simulacionPaper.calibracion.brier); cierres PAPER=\(evaluacion.simulacionPaper.cierres)")
        if CommandLine.arguments.contains("--walk-forward") {
            let cantidad = mercado.values.first?.count ?? 0
            let ventanas = [cantidad / 2, cantidad * 3 / 4, cantidad]
            var finAnterior: Date?
            for limite in ventanas where limite >= 100 {
                let segmento = mercado.mapValues { Array($0.prefix(limite)) }
                let corte = try Modelo.evaluar(segmento)
                guard let inicio = corte.jornadas.first?.fecha, let fin = corte.jornadas.last?.fecha else { continue }
                precondition(finAnterior.map { $0 < inicio } ?? true)
                finAnterior = fin
                print("Walk-forward \(inicio.ISO8601Format()) a \(fin.ISO8601Format()) RMSE modelo=\(corte.rmse), cero=\(corte.rmseCero), Brier=\(corte.simulacionPaper.calibracion.brier)")
            }
        }
        print("OK: compatibilidad, SL/TP, veto y rearmado, tamaño, indicadores, métricas y calibración PAPER")
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
SWIFT
swiftc App/Modelo.swift App/Cartera.swift App/MetricasPaper.swift App/IndicadoresMercado.swift App/ValidacionPaper.swift App/CoordinadorPaper.swift App/EvaluacionCongeladaPaper.swift App/RevisionPronosticos.swift App/Mercado.swift "$temporal/Pruebas.swift" -o "$temporal/pruebas"
"$temporal/pruebas" "$@"
if grep -En 'httpMethod = "POST"|method="POST"' App/CuentaMEXC.swift bridge/mexc_client.py; then
    echo 'Los clientes de MEXC deben ser de solo lectura' >&2
    exit 1
fi
