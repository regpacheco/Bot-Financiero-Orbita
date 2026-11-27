import Charts
import SwiftUI

struct MuestraCotizacionesPaper: Identifiable {
    let fecha: Date
    let precios: [String: Double]
    var id: Date { fecha }
}

struct MonitorCotizacionesPaper: View {
    let par: String
    let muestras: [MuestraCotizacionesPaper]
    let cotizacionActual: Double?
    let posicion: Cartera.Posicion?
    let color: Color
    var alturaGrafica: CGFloat = 155

    private struct Punto: Identifiable {
        let fecha: Date
        let precio: Double
        var id: Date { fecha }
    }

    var body: some View {
        let puntos = muestras.compactMap { muestra in
            muestra.precios[par].map { Punto(fecha: muestra.fecha, precio: $0) }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Cotización reciente · \(par)").font(.headline)
            Text("Consulta cada segundo cuando MEXC responde. Ventana de hasta dos minutos.")
                .font(.caption).foregroundStyle(.secondary)
            if let ultimo = puntos.last {
                LabeledContent("Última cotización registrada",
                               value: "\(precio(ultimo.precio)) USDT · \(ultimo.fecha.formatted(date: .omitted, time: .standard))")
                if let anterior = puntos.dropLast().last {
                    let cambio = ultimo.precio / anterior.precio - 1
                    LabeledContent("Cambio desde la consulta anterior",
                                   value: cambio.formatted(.percent.precision(.fractionLength(3...6))))
                }
                if puntos.count > 1 {
                    Chart(puntos) { punto in
                        LineMark(x: .value("Hora", punto.fecha), y: .value("Precio USDT", punto.precio))
                            .foregroundStyle(color)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) {
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.hour().minute().second())
                        }
                    }
                    .frame(height: alturaGrafica)
                    .accessibilityLabel("Cotizaciones recientes de \(par)")
                }
            } else {
                Text("Esperando cotizaciones de MEXC Spot…").foregroundStyle(.secondary)
            }
            if cotizacionActual == nil && !puntos.isEmpty {
                Text("Cotización sin actualizar.").font(.caption).foregroundStyle(.orange)
            }
            if let posicion {
                LabeledContent("Cantidad en cartera PAPER", value: precio(posicion.unidades) + " " + String(par.dropLast(4)))
                if let cotizacionActual {
                    let valor = posicion.liquidacion(a: cotizacionActual)
                    LabeledContent("Valor estimado al vender", value: importePaper(valor))
                    LabeledContent("Ganancia o pérdida abierta PAPER", value: importePaper(valor - posicion.costo, signo: true))
                }
            }
        }
    }

    private func precio(_ valor: Double) -> String {
        valor.formatted(.number.precision(.significantDigits(1...10)))
    }
}

struct DecisionMercadoPaper: Identifiable {
    enum Accion: String {
        case comprar = "Comprar"
        case vender = "Vender"
        case mantener = "Mantener"
    }

    let par: String
    let accion: Accion
    let motivo: String
    let referencia: Double?
    let unidades: Double?
    let presupuesto: Double?
    var id: String { par }

    var enlaceMEXC: URL? {
        guard par.hasSuffix("USDT"), Mercado.pares.contains(par) else { return nil }
        return URL(string: "https://www.mexc.com/exchange/" + String(par.dropLast(4)) + "_USDT")
    }
}

struct TarjetaDecisionMercadoPaper: View {
    let decision: DecisionMercadoPaper
    var evidencia: EvidenciaSignalPaper? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(decision.par, value: decision.accion.rawValue)
                .fontWeight(.semibold)
                .foregroundStyle(decision.accion == .comprar ? Color.green : decision.accion == .vender ? .orange : .primary)
            Text(decision.motivo).font(.caption).foregroundStyle(.secondary)
            if let referencia = decision.referencia {
                LabeledContent("Precio de referencia", value: referencia.formatted(.number.precision(.significantDigits(1...10))) + " USDT")
            }
            if let presupuesto = decision.presupuesto {
                LabeledContent("Importe de la simulación", value: importePaper(presupuesto))
            }
            if let unidades = decision.unidades {
                LabeledContent("Cantidad PAPER",
                               value: unidades.formatted(.number.precision(.significantDigits(1...10))) + " " + String(decision.par.dropLast(4)))
            }
            if let evidencia {
                DisclosureGroup("Evidencia de la señal") {
                    if let confianza = evidencia.probabilidadUmbral {
                        LabeledContent("Probabilidad estimada de superar el umbral",
                                       value: confianza.formatted(.percent.precision(.fractionLength(1))))
                    }
                    ForEach(evidencia.agentes, id: \.rol) { agente in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(agente.rol).fontWeight(.semibold)
                            Text(agente.observacion)
                            if let acuerdo = agente.coincideConModelo {
                                Text(acuerdo ? "Coincide con el pronóstico" : "Discrepa del pronóstico")
                                    .foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(evidencia.votos) { voto in
                        LabeledContent(voto.rol, value: "Peso \(voto.peso.formatted(.percent.precision(.fractionLength(1)))) · Voto \(voto.pronostico.formatted(.percent.precision(.fractionLength(3))))")
                        if let retorno = voto.retornoMedioValidacion {
                            Text("Validación: \(voto.operacionesValidacion) entradas · resultado neto medio \(retorno.formatted(.percent.precision(.fractionLength(3))))")
                        } else {
                            Text("Sin entradas para medir en validación.")
                        }
                    }
                    if let veto = evidencia.veto {
                        Text("Veto de apertura: \(veto)").foregroundStyle(.orange)
                    }
                }.font(.caption)
            }
            if let enlace = decision.enlaceMEXC {
                Link("Ver \(decision.par) en MEXC", destination: enlace)
            }
        }
    }
}
