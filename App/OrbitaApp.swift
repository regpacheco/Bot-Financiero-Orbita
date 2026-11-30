import UserNotifications
import SwiftUI
import Charts
import UniformTypeIdentifiers

private struct ArchivoExperimento: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var datos: Data
    init(datos: Data) { self.datos = datos }
    init(configuration: ReadConfiguration) throws {
        guard let datos = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.datos = datos
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: datos)
    }
}

private struct InformeExperimento: Encodable {
    let modelo: String
    let fuente: String
    let generadoUTC: Date
    let umbral: Double
    let cupo: Int
    let costoPorLado: Double
    let particiones: [String]
    let epoca: Int
    let metricas: [String: Double]
    let velasPorPar: [String: [Vela]]
    let replay: [JornadaBot]
    let observacionMEXC: [JornadaBot]
}

private let nombreApp = "Órbita"

@main
struct OrbitaApp: App {
    var body: some Scene {
        WindowGroup("Órbita", id: "principal") {
            Panel()
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1_260, height: 820)
    }
}

private enum Seccion: String, CaseIterable, Identifiable {
    case replay = "Replay"
    case bot = "Bot"
    case radar = "Radar", mercado = "Mercado", resumen = "Laboratorio"
    case operaciones = "Operaciones", estrategia = "Estrategia", cerebro = "Cerebro"
    case auditoria = "Auditoría", sistema = "Sistema"
    var id: Self { self }
    var icono: String {
        switch self {
        case .replay: "backward.end"
        case .bot: "brain.head.profile"
        case .radar: "dot.radiowaves.left.and.right"
        case .mercado: "chart.xyaxis.line"
        case .resumen: "gauge.with.dots.needle.33percent"
        case .operaciones: "arrow.left.arrow.right"
        case .estrategia: "slider.horizontal.3"
        case .cerebro: "brain"
        case .auditoria: "checklist"
        case .sistema: "gearshape"
        }
    }
}

private enum VistaCartera: String, CaseIterable, Identifiable {
    case paper = "Cartera PAPER"
    case mexc = "Cartera MEXC"

    var id: Self { self }
}

private struct Incidente: Identifiable {
    let id = UUID()
    let fecha = Date()
    let mensaje: String
}

@MainActor
private struct Panel: View {
    @State private var seccion: Seccion = {
        let entorno = ProcessInfo.processInfo.environment
        if entorno["ORBITA_BRAIN_ON_LAUNCH"] == "1" { return .cerebro }
        return entorno["ORBITA_PANEL_PAPER"] == "1" ? .operaciones : .bot
    }()
    @State private var resultado: Evaluacion?
    @Environment(\.scenePhase) private var faseEscena
    @State private var aprendizajeRapido: AprendizajePorCotizacion?
    @State private var ultimoGuardadoRapido: Date?
    @AppStorage("orbita.aprendizaje.cotizacion.v1") private var memoriaRapida = Data()
    @State private var revision = RevisionPronosticos()
    @AppStorage("orbita.revision.demo.v1") private var revisionDemo = Data()
    @AppStorage("orbita.revision.mexc.v1") private var revisionMEXC = Data()
    @AppStorage("orbita.aprendizaje.demo.v1") private var aprendizajeDemo = Data()
    @AppStorage("orbita.aprendizaje.mexc.v1") private var aprendizajeMEXC = Data()
    @State private var fuente = "Sin datos"
    @State private var cargando = false
    @State private var errores: [Incidente] = []
    @State private var consulta = ""
    @State private var detalle: Senal?
    @State private var detalleOperacion: Operacion?
    @State private var cartera = Cartera()
    @State private var cotizaciones: [String: Double] = [:]
    @State private var fechaCotizacion: Date?
    @State private var muestrasCotizacionesPaper: [MuestraCotizacionesPaper] = []
    @State private var aviso: String?
    @AppStorage("orbita.paper.umbral.v1") private var umbralPaper = Modelo.umbralPaperInicial
    @State private var limite = Modelo.maxPosiciones
    @State private var historialVelas: [String: [Vela]] = [:]
    @State private var filtroAuditoria = false
    @State private var vistaCartera = VistaCartera.paper
    @State private var mostrarMEXCDemo = false
    @State private var consultandoSaldoSpot = false
    @State private var errorSaldoSpot: String?
    @AppStorage("orbita.replay.paso") private var pasoReplay = 0
    @State private var operacionesPausadas = false
    @AppStorage("orbita.cartera.demo") private var demoGuardada = Data()
    @AppStorage("orbita.cartera.mexc") private var mexcGuardada = Data()
    @State private var conectar = false
    @State private var ultimoParSpot: String?
    @State private var recargaOrdenSpot = 0
    @State private var cuenta: CuentaMEXC?
    @State private var saldos: [CuentaMEXC.Balance] = []
    @State private var mensajeCuenta = ""
    @State private var enviando = false
    @State private var ultimoCiclo: Date?
    @State private var falloMercado: String?
    @State private var falloCotizaciones: String?
    @AppStorage("orbita.mercado.automatico") private var automatico = true
    @AppStorage("orbita.inicio.visto") private var inicioVisto = false
    @State private var jornadaIndice = 0
    @State private var reproduciendo = false
    @State private var replayActivo = false
    @State private var decisionAbierta: DecisionBot?
    @State private var verObservacion = false
    @State private var observar = false
    @AppStorage("orbita.bot.paper.automatico") private var botPaper = true
    @State private var estadoBot: String?
    @State private var pruebaPaper: String?
    @AppStorage("orbita.observacion.v1") private var observacionGuardada = Data()
    @State private var exportando = false
    @State private var archivo: ArchivoExperimento?

    private var observadas: [JornadaBot] {
        (try? JSONDecoder().decode([JornadaBot].self, from: observacionGuardada)) ?? []
    }

    private var jornada: JornadaBot? {
        guard let jornadas = resultado?.jornadas, jornadas.indices.contains(jornadaIndice) else { return nil }
        return jornadas[jornadaIndice]
    }

    private let fondo = Color(red: 0.043, green: 0.056, blue: 0.081)
    private let tarjeta = Color(red: 0.052, green: 0.071, blue: 0.092)
    private let acento = Color(red: 0.38, green: 0.79, blue: 1)

    var body: some View {
        panelConOrdenes
            .sheet(isPresented: $mostrarMEXCDemo) { MEXCDemoWeb() }
            .task { await prepararInicio() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                ProcesoPuentePaper.compartido.detener()
            }
            .onChange(of: faseEscena) { _, fase in
                if fase != .active { guardarAprendizajeRapido() }
            }
            .task(id: automatico) { await actualizarMercadoAutomaticamente() }
            .task(id: automatico && fuente == "MEXC Spot") { await seguirCotizaciones() }
            .task { await entrenarConJornadasDeEjemplo() }
            .task(id: reproduciendo) { await reproducirJornadas() }
            .alert("Órbita PAPER", isPresented: Binding(get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
                Button("OK") { aviso = nil }
            } message: {
                Text(aviso ?? "")
            }
    }

    private var distribucion: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if geometry.size.width >= 1020 {
                    cabecera
                    Divider()
                    HStack(spacing: 0) {
                        ScrollView { menu }
                            .frame(width: 178)
                        Divider()
                        panelContenido(ancho: geometry.size.width - 179)
                    }
                } else {
                    ScrollView(.horizontal) { cabecera }
                    Divider()
                    selectorSeccion
                    Divider()
                    panelContenido(ancho: geometry.size.width)
                }
            }
        }
        .background(LinearGradient(colors: [fondo, Color(red: 0.07, green: 0.12, blue: 0.16), fondo], startPoint: .topLeading, endPoint: .bottomTrailing))
        .tint(acento)
    }

    private var panelConDetalles: some View {
        distribucion
            .sheet(item: $decisionAbierta) { decision in fichaDecision(decision) }
            .sheet(item: $detalle) { senal in
                VStack(alignment: .leading, spacing: 18) {
                    ficha(senal.par, senal: senal)
                    Button("Cerrar detalle") { detalle = nil }.keyboardShortcut(.cancelAction)
                }
                .padding(24).frame(idealWidth: 480)
            }
            .sheet(item: $detalleOperacion) { operacion in fichaOperacion(operacion) }
    }

    private var panelConOrdenes: some View {
        panelConDetalles
            .fileExporter(isPresented: $exportando, document: archivo, contentType: .json,
                          defaultFilename: "Orbita-experimento") { respuesta in
                if case .failure(let error) = respuesta { aviso = error.localizedDescription }
            }
            .sheet(isPresented: $conectar) { pantallaCuenta }

    }

    private func fichaDecision(_ decision: DecisionBot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(decision.par).font(.title.bold())
            LabeledContent("Pronóstico", value: porcentaje(decision.pronostico))
            LabeledContent("Cierre conocido al decidir", value: precioTexto(decision.precio))
            LabeledContent("Control de riesgo", value: decision.motivo)
            if let entrada = decision.apertura, let salida = decision.cierre, let neto = decision.neto {
                LabeledContent("Compra simulada", value: precioTexto(entrada))
                LabeledContent("Venta simulada", value: precioTexto(salida))
                LabeledContent("Resultado tras comisiones", value: porcentaje(neto))
            } else {
                Text(decision.aprobada ? "Señal observada sin ejecución" : "Permanecer en efectivo")
                    .foregroundStyle(.secondary)
            }
            Button("Cerrar") { decisionAbierta = nil }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(width: 470)
    }

    private func fichaOperacion(_ operacion: Operacion) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(operacion.par).font(.title.bold())
            LabeledContent("Fecha UTC", value: fecha(operacion.fecha))
            LabeledContent("Pronóstico", value: porcentaje(operacion.pronostico))
            LabeledContent("Resultado neto", value: porcentaje(operacion.neto))
            Button("Cerrar detalle") { detalleOperacion = nil }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(width: 400)
    }

    private func prepararInicio() async {
        if !inicioVisto {
            conectar = true
            inicioVisto = true
        }
        if resultado == nil && !automatico { await ejecutar(mexc: false) }
    }

    private func actualizarMercadoAutomaticamente() async {
        guard automatico else { return }
        if resultado == nil { await ejecutar(mexc: false) }
        while !Task.isCancelled {
            if !cargando && (fuente != "MEXC Spot" || resultado?.fecha != Modelo.inicioDiaUTC()) {
                await ejecutar(mexc: true, silencioso: true)
            }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }

    private func seguirCotizaciones() async {
        guard automatico, fuente == "MEXC Spot" else { return }
        let reloj = ContinuousClock()
        while !Task.isCancelled {
            let inicio = reloj.now
            let recibidas = await actualizarPrecios()
            let intervalo: Duration = recibidas ? .seconds(1) : .seconds(10)
            let siguiente = recibidas ? inicio.advanced(by: intervalo) : reloj.now.advanced(by: intervalo)
            do { try await reloj.sleep(until: siguiente) } catch { return }
        }
    }

    private func entrenarConJornadasDeEjemplo() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard !cargando, fuente == "Datos sintéticos", !automatico || falloMercado != nil else { continue }
            await ejecutar(mexc: false, avanzar: true, silencioso: true)
        }
    }

    private func reproducirJornadas() async {
        guard reproduciendo else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard jornadaIndice + 1 < (resultado?.jornadas.count ?? 0) else {
                reproduciendo = false
                return
            }
            jornadaIndice += 1
        }
    }

    private var selectorSeccion: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Seccion.allCases) { item in
                    Button {
                        consulta = ""
                        seccion = item
                    } label: {
                        Label(item.rawValue, systemImage: item.icono)
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(seccion == item ? acento.opacity(0.14) : .clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(seccion == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private func panelContenido(ancho: CGFloat) -> some View {
        ScrollView(ancho < 840 ? [.vertical, .horizontal] : [.vertical]) {
            VStack(alignment: .leading, spacing: 20) {
                if seccion != .bot {
                    Text(seccion.rawValue).font(.system(size: 29, weight: .semibold))
                }
                contenido
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(26)
            .frame(width: max(840, ancho))
        }
    }

    @AppStorage("orbita.avisos.mac") private var avisosMac = false
    @AppStorage("orbita.avisos.mac.registro") private var registroAvisosMac = ""
    @State private var estadoAvisosMac: String?

    private func actualizarPermisoAvisosMac() async {
        do {
            let concedido = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            estadoAvisosMac = concedido ? nil : "Activa las notificaciones de Órbita en Ajustes del Sistema."
            if !concedido { avisosMac = false }
        } catch {
            estadoAvisosMac = "macOS no pudo habilitar los avisos."
            avisosMac = false
        }
    }

    @AppStorage("orbita.avisos.imessage") private var avisosIMessage = false
    @AppStorage("orbita.avisos.imessage.registro") private var registroIMessage = ""
    @State private var estadoIMessage: String?
    @State private var probandoIMessage = false

    private func probarIMessage() async {
        guard let numero = AvisosMensajes.numeroGuardado else { return }
        probandoIMessage = true
        defer { probandoIMessage = false }
        let enviado = await AvisosMensajes.enviar("Órbita PAPER · Prueba de avisos automáticos.", a: numero)
        estadoIMessage = enviado ? "Mensaje de prueba enviado. Confirma la recepción en el iPhone."
            : "Mensajes no aceptó el envío. Revisa la cuenta de iMessage y el permiso en Ajustes del Sistema → Privacidad y seguridad → Automatización."
    }

    private func avisarPorIMessage(_ decisiones: [DecisionMercadoPaper], dia: String) {
        guard avisosIMessage, let numero = AvisosMensajes.numeroGuardado else { return }
        var registro = Set(registroIMessage.split(separator: "|").map(String.init).filter { $0.hasPrefix(dia + ":") })
        let nuevas = decisiones.filter { registro.insert("\(dia):\($0.par):\($0.accion.rawValue)").inserted }
        guard !nuevas.isEmpty else { return }
        registroIMessage = registro.sorted().joined(separator: "|")
        Task {
            let texto = nuevas.map { decision in
                "\(decision.accion.rawValue) \(decision.par). \(decision.motivo)"
            }.joined(separator: "\n")
            if await AvisosMensajes.enviar("Órbita PAPER · Señales para revisar en MEXC\n" + texto, a: numero) {
                estadoIMessage = "Último aviso enviado a Mensajes."
            } else {
                avisosIMessage = false
                estadoIMessage = "Avisos pausados: Mensajes no aceptó el envío. Revisa el permiso de Automatización y usa la prueba."
            }
        }
    }

    private func avisarOportunidades() {
        guard avisosMac || avisosIMessage else { return }
        let dia = String(Modelo.inicioDiaUTC().ISO8601Format().prefix(10))
        let decisiones = decisionesMercadoPaper().filter { $0.accion != .mantener }
        avisarPorIMessage(decisiones, dia: dia)
        guard avisosMac else { return }
        var registro = Set(registroAvisosMac.split(separator: "|").map(String.init).filter { $0.hasPrefix(dia + ":") })
        var nuevos: [(id: String, titulo: String, mensaje: String)] = []
        for decision in decisiones {
            let id = "\(dia):\(decision.par):\(decision.accion.rawValue)"
            guard registro.insert(id).inserted else { continue }
            nuevos.append((id, "\(decision.accion.rawValue) · \(decision.par)", decision.motivo))
        }
        guard !nuevos.isEmpty else { return }
        registroAvisosMac = registro.sorted().joined(separator: "|")
        Task {
            for aviso in nuevos {
                let contenido = UNMutableNotificationContent()
                contenido.title = aviso.titulo
                contenido.subtitle = "Señal de Órbita PAPER"
                contenido.body = aviso.mensaje
                contenido.sound = .default
                do {
                    try await UNUserNotificationCenter.current().add(
                        UNNotificationRequest(identifier: aviso.id, content: contenido, trigger: nil))
                } catch {
                    estadoAvisosMac = "macOS no pudo registrar un aviso."
                    registroAvisosMac = registroAvisosMac.split(separator: "|")
                        .map(String.init).filter { $0 != aviso.id }.joined(separator: "|")
                }
            }
        }
    }

    @State private var parConsola = "BTCUSDT"
    @State private var velasConsola = false
    @State private var indicadoresConsola = Set(IndicadorGrafica.allCases)

    private var panelBot: some View {
        let estado = cargando ? "Analizando" : (resultado == nil ? "En espera" : "Pronósticos listos")
        let precio = mercadoConCotizaciones ? cotizaciones[parConsola] : nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Consola de Órbita").font(.system(size: 34, weight: .semibold, design: .rounded))
                    Label(estado, systemImage: cargando ? "waveform" : "circle.fill")
                        .foregroundStyle(.mint).font(.caption.monospaced())
                }
                Spacer()
                Button("Cerebro", systemImage: "brain") { seccion = .cerebro }
                Button("Radar", systemImage: "location") { seccion = .radar }
                Button("PAPER", systemImage: "wallet.bifold") { seccion = .operaciones }
            }
            HStack(alignment: .top, spacing: 10) {
                bloque("Mercado · \(parConsola)") {
                    HStack {
                        Picker("Par", selection: $parConsola) {
                            ForEach(Mercado.pares, id: \.self) { Text($0).tag($0) }
                        }.frame(width: 170)
                        Spacer()
                        Picker("Gráfica de mercado", selection: $velasConsola) {
                            Text("En vivo").tag(false)
                            Text("Velas · 30 días").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 195)
                    }
                    if velasConsola {
                        velasDiariasConsola
                    } else {
                        MonitorCotizacionesPaper(par: parConsola, muestras: muestrasCotizacionesPaper,
                                                  cotizacionActual: precio, posicion: nil, color: .mint,
                                                  alturaGrafica: 235)
                    }
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 10) {
                    bloque("Decisión PAPER · \(parConsola)") {
                        if let decision = decisionesMercadoPaper().first(where: { $0.par == parConsola }) {
                            Text(decision.accion.rawValue).font(.headline.monospaced())
                                .foregroundStyle(decision.accion == .comprar ? Color.mint : decision.accion == .vender ? .orange : .secondary)
                            Text(decision.motivo).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Esperando pronóstico vigente y cotización de MEXC.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        LabeledContent("Umbral de entrada", value: porcentaje(umbralAplicado, signo: false))
                            .font(.caption.monospaced())
                    }
                    bloque("Señales destacadas") {
                        let filas = Array((resultado?.senales ?? []).prefix(4))
                        if filas.isEmpty {
                            Text("Esperando el primer análisis.").foregroundStyle(.secondary)
                        }
                        ForEach(filas) { senal in
                            Button { detalle = senal } label: {
                                HStack {
                                    Text(senal.par).font(.callout.monospaced().weight(.semibold))
                                    Spacer()
                                    Text(porcentaje(senal.pronostico))
                                        .monospacedDigit().foregroundStyle(senal.pronostico >= 0 ? Color.green : Color.red)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }

                    bloque("Cartera PAPER") {
                        LabeledContent("Posiciones abiertas", value: String(cartera.posiciones.count))
                        LabeledContent("Saldo disponible", value: importePaper(cartera.saldo))
                        LabeledContent("PnL realizado", value: importePaper(cartera.cerradas.reduce(0) { $0 + $1.ganancia }, signo: true))
                        Text(estadoPaper).font(.caption).foregroundStyle(.secondary)
                    }
                    etapaBot("Pruebas históricas", detalle: "Operaciones de la simulación",
                             valor: String(resultado?.operaciones ?? 0),
                             icono: "chart.line.uptrend.xyaxis", color: acento, destino: .resumen)
                }.frame(width: 246)
            }
            bloque("Mapa de señales") {
                MapaSenalesOrbita(senales: resultado?.senales ?? [])
                Button("Abrir Cerebro", systemImage: "brain") { seccion = .cerebro }
            }
            bloque("Bitácora de cotizaciones") {
                let muestras = muestrasCotizacionesPaper.suffix(5).reversed()
                if muestras.isEmpty {
                    Text("Esperando muestras de MEXC Spot.").foregroundStyle(.secondary)
                }
                ForEach(Array(muestras)) { muestra in
                    HStack {
                        Text(muestra.fecha.formatted(date: .omitted, time: .standard)).foregroundStyle(.secondary)
                        Text("MEXC Spot").foregroundStyle(.mint)
                        Text("\(muestra.precios.count) pares")
                        Spacer()
                        if let valor = muestra.precios[parConsola] {
                            Text(parConsola + "  " + precioTexto(valor))
                        }
                    }.padding(.vertical, 2)
                    Divider()
                }
            }.font(.caption.monospaced())

            indicadores
            VStack(alignment: .leading) {
                bloque("Actividad del Bot") {
                    LabeledContent("Último análisis", value: ultimoCiclo?.formatted(date: .omitted, time: .shortened) ?? "—")
                    LabeledContent("Última cotización", value: fechaCotizacion?.formatted(date: .omitted, time: .standard) ?? "—")
                    LabeledContent("Activos analizados", value: String(resultado?.senales.count ?? 0))
                    if replayActivo, let jornada {
                        LabeledContent("Replay UTC", value: String(jornada.fecha.ISO8601Format().prefix(10)))
                        LabeledContent("Compras simuladas", value: String(jornada.decisiones.filter(\.aprobada).count))
                    }
                    Button("Abrir replay", systemImage: "backward.end") { seccion = .replay }
                    Toggle("Actualizar mercado automáticamente", isOn: $automatico)
                    Toggle("Avisar oportunidades en esta Mac", isOn: $avisosMac)
                        .onChange(of: avisosMac) { _, activo in
                            if activo { Task { await actualizarPermisoAvisosMac() } }
                        }
                    if let estadoAvisosMac {
                        Text(estadoAvisosMac).font(.caption).foregroundStyle(.secondary)
                    }
                    if let numero = AvisosMensajes.numeroGuardado {
                        Toggle("Avisar compras y ventas por iMessage", isOn: $avisosIMessage)
                        Button("Probar iMessage · •••• \(numero.suffix(4))") {
                            Task { await probarIMessage() }
                        }.disabled(probandoIMessage)
                        if let estadoIMessage { Text(estadoIMessage).font(.caption).foregroundStyle(.secondary) }
                    }
                    LabeledContent("Estado del bot PAPER", value: estadoPaper)
                    if let mejor = resultado?.senales.first {
                        LabeledContent("Mejor pronóstico / umbral PAPER",
                                       value: "\(porcentaje(mejor.pronostico)) / \(porcentaje(umbralAplicado, signo: false))")
                    }
                    LabeledContent("Dinero real", value: cuenta == nil ? "Cuenta desconectada" : "Consulta de saldo e historial")
                    Toggle("Operar automáticamente en PAPER", isOn: $botPaper)
                        .onChange(of: botPaper) { _, activo in
                            estadoBot = nil
                            if activo && !cargando { procesarBotPaper() }
                        }
                    if botPaper {
                        Text(fuente == "Datos sintéticos"
                             ? "En modo de ejemplo, el bot avanza un día aproximadamente cada 45 s mientras Órbita está abierta."
                             : "En MEXC PAPER, el bot usa el pronóstico vigente para abrir o reemplazar posiciones.")
                            .font(.caption).foregroundStyle(.secondary)
                        LabeledContent("Última jornada PAPER", value: cartera.ultimaJornadaBot.map {
                            String($0.ISO8601Format().prefix(10))
                        } ?? "—")
                        if let estadoBot { Text(estadoBot).font(.caption).foregroundStyle(.secondary) }
                    }
                    Toggle("Pausa manual del bot PAPER", isOn: $operacionesPausadas)
                        .onChange(of: operacionesPausadas) { _, pausadas in
                            if !pausadas && !cargando { procesarBotPaper() }
                        }
                    Toggle("Observar señales MEXC en PAPER", isOn: $observar)
                        .onChange(of: observar) { _, activo in if activo { registrarObservacion() } }
                    LabeledContent("Observación", value: !observar || !automatico ? "Pausada" : (fuente == "MEXC Spot" && falloMercado == nil && falloCotizaciones == nil && fechaCotizacion != nil ? "Activa" : "Esperando datos de MEXC"))
                    Button("Probar compra y venta PAPER", systemImage: "checkmark.circle") {
                        comprobarEjecucionPaper()
                    }
                    if let pruebaPaper {
                        Text(pruebaPaper).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Exportar experimento", systemImage: "square.and.arrow.up") { exportarExperimento() }
                        .disabled(resultado == nil)
                    if let fallo = falloMercado ?? falloCotizaciones {
                        Text(fallo).font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private var velasDiariasConsola: some View {
        let velas = Array((historialVelas[parConsola] ?? []).suffix(30))
        let posicion = cartera.posiciones.first { $0.par == parConsola }
        return VStack(alignment: .leading, spacing: 8) {
            Text(fuente + " · Velas diarias cerradas").font(.caption.monospaced()).foregroundStyle(.secondary)
            if velas.isEmpty {
                Text("Historial diario pendiente para este par.").foregroundStyle(.secondary)
            } else {
                SelectorIndicadoresGrafica(seleccion: $indicadoresConsola)
                Chart {
                    ForEach(velas, id: \.inicio) { vela in
                    let dia = Date(timeIntervalSince1970: Double(vela.inicio) / 1000)
                    let color: Color = vela.cierre >= vela.apertura ? .mint : .pink
                    RuleMark(x: .value("Día", dia), yStart: .value("Mínimo", vela.minimo ?? min(vela.apertura, vela.cierre)),
                             yEnd: .value("Máximo", vela.maximo ?? max(vela.apertura, vela.cierre))).foregroundStyle(color)
                    BarMark(x: .value("Día", dia), yStart: .value("Cuerpo inferior", min(vela.apertura, vela.cierre)),
                            yEnd: .value("Cuerpo superior", max(vela.apertura, vela.cierre)), width: .fixed(6)).foregroundStyle(color)
                    }
                    SuperposicionIndicadores(velas: historialVelas[parConsola] ?? [], dias: 30, seleccion: indicadoresConsola)
                    if let posicion {
                        RuleMark(y: .value("Entrada PAPER", posicion.entrada))
                            .foregroundStyle(acento).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        RuleMark(y: .value("Stop loss", posicion.plan.stopLoss))
                            .foregroundStyle(Color.pink).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        RuleMark(y: .value("Take profit", posicion.plan.takeProfit))
                            .foregroundStyle(Color.mint).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 310)
                .accessibilityLabel("Velas diarias de \(parConsola)")
                if let posicion {
                    HStack(spacing: 14) {
                        Text("Entrada " + precioTexto(posicion.entrada)).foregroundStyle(acento)
                        Text("Stop " + precioTexto(posicion.plan.stopLoss)).foregroundStyle(.pink)
                        Text("Objetivo " + precioTexto(posicion.plan.takeProfit)).foregroundStyle(.mint)
                    }.font(.caption2.monospaced())
                }
                Text("Volumen diario").font(.caption.monospaced()).foregroundStyle(.secondary)
                Chart(velas, id: \.inicio) { vela in
                    BarMark(x: .value("Día", Date(timeIntervalSince1970: Double(vela.inicio) / 1000)),
                            y: .value("Volumen", vela.volumen))
                        .foregroundStyle(acento.opacity(0.65))
                }
                .chartXAxis(.hidden)
                .frame(height: 48)
                .accessibilityLabel("Volumen diario de \(parConsola)")
            }
        }
    }

    private func etapaBot(_ nombre: String, detalle: String, valor: String,
                          icono: String, color: Color, destino: Seccion) -> some View {
        Button { seccion = destino } label: {
            VStack(alignment: .leading, spacing: 7) {
                Label(nombre, systemImage: icono).font(.headline).foregroundStyle(color)
                Text(detalle).font(.caption).foregroundStyle(.secondary)
                Text(valor).font(.caption.monospaced()).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.24)) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var cabecera: some View {
        HStack(spacing: 16) {
            Image(systemName: "circle.dotted.circle")
                .font(.system(size: 25, weight: .semibold)).foregroundStyle(acento)
            Text(nombreApp).font(.system(size: 24, weight: .bold))
            insignia("PAPER", color: acento)
            Spacer()
            if cargando { ProgressView().controlSize(.small) }
            Label(fuente, systemImage: "circle.fill")
                .font(.caption.monospaced())
                .foregroundStyle(fuente == "MEXC Spot" ? Color.mint : Color.secondary)
            Button("Bot", systemImage: "brain.head.profile") { seccion = .bot }
                .buttonStyle(.borderedProminent)
            Button(cuenta == nil ? "Conectar MEXC" : "Cuenta MEXC", systemImage: "person.crop.circle") { conectar = true }.disabled(enviando)

        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .background(tarjeta)
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Seccion.allCases.filter { $0 != .bot }) { item in
                Button {
                    consulta = ""
                    seccion = item
                } label: {
                    Label(item.rawValue, systemImage: item.icono)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(seccion == item ? acento.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(alignment: .leading) {
                            if seccion == item {
                                Capsule().fill(acento).frame(width: 2, height: 19).accessibilityHidden(true)
                            }
                        }
                        .foregroundStyle(seccion == item ? acento : .primary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("MEXC SPOT · USDT").font(.caption.monospaced()).foregroundStyle(.secondary)
                .padding(10)
        }
        .padding(12)
        .frame(width: 178)
    }

    @ViewBuilder private var contenido: some View {
        switch seccion {
        case .bot:
            panelBot
        case .replay:
            panelReplay
        case .auditoria:
            Picker("Registro", selection: $verObservacion) {
                Text("Señales actuales").tag(false)
                Text("Observación MEXC").tag(true)
            }.pickerStyle(.segmented).frame(maxWidth: 380)
            if verObservacion {
                bloque("Historial de observación") {
                    if observadas.isEmpty { Text("Todavía no hay jornadas observadas de MEXC.").foregroundStyle(.secondary) }
                    ForEach(observadas.reversed()) { dia in
                        DisclosureGroup("\(dia.fecha.ISO8601Format().prefix(10)) UTC") { listaDecisiones(dia) }
                    }
                }
            } else if replayActivo, let jornada {
                bloque("Decisiones del replay") { listaDecisiones(jornada) }
            } else {
            indicadores
            bloque("Decisiones de la última evaluación") {
                Toggle("Solo candidatas", isOn: $filtroAuditoria)
                tabla(orden: filtroAuditoria ? Array(candidatos) : (resultado?.senales ?? []))
            }
            }
            bitacora
        case .radar:
            if replayActivo, let jornada {
                bloque("Radar del replay") { listaDecisiones(jornada) }
            } else {
            indicadores
            bloque("Pronósticos destacados") {
                Chart(Array((resultado?.senales ?? []).prefix(6))) { senal in
                    BarMark(x: .value("Pronóstico (%)", senal.pronostico * 100),
                            y: .value("Activo", String(senal.par.dropLast(4))))
                    .foregroundStyle(senal.pronostico >= 0 ? Color.green : Color.red)
                }.frame(height: 190)
            }
            bloque("Candidatos para la siguiente vela") {
                Button("Abrir candidatas en PAPER", systemImage: "play.fill") {
                    Task { await operar(Array(candidatos.map(\.par))) }
                }.disabled(candidatos.isEmpty || cargando)
                tabla(orden: Array(candidatos))
            }
            }
        case .mercado:
            pantallaMercado
        case .resumen:
            if let resultado {
                LaboratorioBacktestOrbita(resultado: resultado, fuente: fuente) { operacion in
                    detalleOperacion = operacion
                }
                bloque("Evaluación de la estrategia PAPER") {
                    DisclosureGroup("Ver métricas, referencias y calibración") {
                        resumenSimulacionPaper(resultado.simulacionPaper)
                    }
                }
            } else {
                bloque("Laboratorio de pruebas") {
                    Text("Esperando el primer análisis histórico.").foregroundStyle(.secondary)
                    if cargando { ProgressView().controlSize(.small) }
                }
            }
        case .operaciones:
            operacionesPaper
        case .estrategia:
            bloque("Etapas de la estrategia") {
                LabeledContent("1 · Datos", value: "Velas diarias de pares con historial válido")
                LabeledContent("2 · Variables", value: "20 rezagos, SMA 20 y volatilidad")
                LabeledContent("3 · Entrenamiento", value: "70 % cronológico · ajuste y escalado")
                LabeledContent("4 · Validación", value: "15 % · mejor época")
                LabeledContent("5 · Prueba", value: "15 % · MAE y RMSE")
                LabeledContent("6 · Señal y riesgo", value: "Umbral, ranking, cupo y saldo")
                LabeledContent("7 · Ejecución y registro", value: "Cartera PAPER o confirmación manual en Spot")
            }
            bloque("Reglas de ejecución") {
                Slider(value: $umbralPaper, in: 0...0.02, step: 0.001) {
                    Text("Umbral de compra PAPER")
                }
                Text(porcentaje(umbralPaper, signo: false)).monospacedDigit()
                Stepper("Máximo simultáneo: \(limite)", value: $limite, in: 1...10)
                Button("Aplicar y recalcular", systemImage: "arrow.clockwise") {
                    Task { await ejecutar(mexc: fuente == "MEXC Spot", reutilizar: true) }
                }.disabled(cargando || historialVelas.isEmpty)
                LabeledContent("Asignación por operación", value: "PAPER: \(dinero(Modelo.presupuestoPaper)) · Backtest: 2.5 % del capital del día")
                LabeledContent("Costo supuesto por lado", value: "0.1 %")
                Text("El backtest usa la apertura y el cierre de la siguiente vela. La cartera PAPER usa el precio disponible al pulsar comprar o cerrar.")
                    .foregroundStyle(.secondary)
            }
        case .cerebro:
            cerebro
        case .sistema:
            bloque("Conexión") {
                LabeledContent("Modo", value: "PAPER local")
                LabeledContent("Fuente actual", value: fuente)
                LabeledContent("API", value: "Datos públicos de MEXC Spot")
                LabeledContent("Última consulta de precios", value: fechaCotizacion?.formatted(date: .abbreviated, time: .standard) ?? "—")
                Toggle("Actualización automática", isOn: $automatico)
                LabeledContent("Frecuencia", value: "Cotizaciones cada segundo · modelo diario")
                LabeledContent("Historial común", value: "\(historialVelas.values.first?.count ?? 0) velas por activo")
                if fuente == "MEXC Spot" {
                    let omitidos = Mercado.pares.filter { historialVelas[$0] == nil }
                    if !omitidos.isEmpty {
                        Text("Pares sin historial válido: " + omitidos.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Cuenta Spot", value: cuenta == nil ? "Desconectada" : "Conectada")
                if let fallo = falloMercado ?? falloCotizaciones { Text(fallo).foregroundStyle(.orange) }
                Button("Usar datos de ejemplo") {
                    automatico = false
                    Task { await ejecutar(mexc: false) }
                }.disabled(cargando)
            }
            bloque("Cuenta Spot real") {
                Text(cuenta == nil ? "Conecta tu cuenta con una clave de solo lectura para consultar saldos." : "Cuenta conectada para esta sesión.")
                Button("Administrar cuenta MEXC") { conectar = true }
            }
            bloque("Fondos reales") {
                Text("PAPER usa saldo virtual. Cuando decidas operar con fondos reales, el depósito y las órdenes se gestionan en tu cuenta de MEXC.")
                    .foregroundStyle(.secondary)
                Link("Consultar depósitos en MEXC", destination: URL(string: "https://www.mexc.com/es/support/crypto-deposit-withdrawals")!)
            }
            bitacora
        }
    }

    private func resumenSimulacionPaper(_ simulacion: SimulacionPaper) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Patrimonio estimado al final", value: dinero(simulacion.curva.last?.saldo ?? Modelo.capitalInicial))
            LabeledContent("Ganancia o pérdida realizada", value: dinero(simulacion.resultadoRealizado))
            LabeledContent("Resultado estimado de posiciones abiertas", value: dinero(simulacion.resultadoAbierto))
            LabeledContent("Aperturas / cierres", value: "\(simulacion.aperturas) / \(simulacion.cierres)")
            LabeledContent("Posiciones que quedaron abiertas", value: String(simulacion.posicionesAbiertas))
            let m = simulacion.metricas
            LabeledContent("Acierto de operaciones cerradas", value: m.acierto.map { porcentaje($0) } ?? "Sin cierres")
            LabeledContent("Intervalo de Wilson al 95%", value: m.wilson.map { "\(porcentaje($0.lowerBound)) a \(porcentaje($0.upperBound))" } ?? "Sin cierres")
            LabeledContent("Expectativa por cierre", value: m.expectativa.map { dinero($0) } ?? "Sin cierres")
            LabeledContent("Profit factor", value: m.factor.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "Sin pérdidas observadas")
            LabeledContent("Caída máxima", value: porcentaje(m.caida))
            LabeledContent("Sharpe diario anualizado", value: m.sharpe.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "Datos insuficientes")
            LabeledContent("Recompensa/riesgo neto del plan", value: (Cartera.Plan.recompensaFraccional / Cartera.Plan.perdidaFraccional).formatted(.number.precision(.fractionLength(2))))
            LabeledContent("Acierto de equilibrio del plan", value: porcentaje(Cartera.Plan.perdidaFraccional / (Cartera.Plan.perdidaFraccional + Cartera.Plan.recompensaFraccional)))
            Text("Resultados simulados. El backtest aplica los controles a la apertura diaria y valora al cierre. En PAPER en vivo los controles revisan las cotizaciones recibidas.")
                .font(.caption).foregroundStyle(.secondary)
            Chart(simulacion.curva) { punto in
                LineMark(x: .value("Fecha", punto.fecha), y: .value("Patrimonio", punto.saldo))
                    .foregroundStyle(acento)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 180)
            let bases = simulacion.referencias
            Text("Referencias de prueba temporal").font(.headline)
            LabeledContent("Modelo intradía de referencia", value: porcentaje(bases.modelo))
            LabeledContent("Comprar y mantener · pesos iguales", value: porcentaje(bases.mantener))
            LabeledContent("Azar determinista · mismo número de entradas", value: porcentaje(bases.azar))
            LabeledContent("Precio sobre SMA20 · intradía", value: porcentaje(bases.sma20))
            Text("Comparaciones exploratorias con costos. Los presupuestos y el tiempo invertido pueden diferir.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Calibración fuera de muestra").font(.headline)
            LabeledContent("Brier · menor es mejor", value: simulacion.calibracion.brier.formatted(.number.precision(.fractionLength(4))))
            Chart {
                ForEach(simulacion.calibracion.puntos) { punto in
                    PointMark(x: .value("Probabilidad estimada", punto.pronosticada),
                              y: .value("Frecuencia observada", punto.observada))
                    .symbolSize(Double(min(100, 20 + punto.cantidad)))
                }
            }
            .chartXScale(domain: 0...1).chartYScale(domain: 0...1).frame(height: 140)
            Text("Probabilidad de superar el umbral. Ajustada solo en validación y medida en prueba.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var estadoPaper: String {
        if let bloqueo = cartera.bloqueo { return "Entradas bloqueadas · " + bloqueo }
        if !botPaper { return "Automatización desactivada" }
        if operacionesPausadas { return "Pausado por ti" }
        if cargando { return "Activo · procesando datos" }
        guard let resultado else { return "Activo · esperando el primer análisis" }
        if fuente == "MEXC Spot" {
            if !automatico { return "En espera · actualización de MEXC desactivada" }
            if resultado.fecha != Modelo.inicioDiaUTC() || falloMercado != nil || falloCotizaciones != nil {
                return "Activo · esperando datos de MEXC"
            }
            guard let fechaCotizacion, Date().timeIntervalSince(fechaCotizacion) < 120 else {
                return "Activo · esperando cotizaciones"
            }
        }
        let elegibles = resultado.senales.filter { $0.pronostico >= umbralAplicado }
        if elegibles.isEmpty {
            return cartera.posiciones.isEmpty
                ? "Activo · esperando una señal que alcance el umbral"
                : "Activo · conserva posiciones mientras espera un reemplazo"
        }
        if fuente == "MEXC Spot", !elegibles.contains(where: { cotizaciones[$0.par] != nil }) {
            return "Activo · esperando cotización de los candidatos"
        }
        if cartera.posiciones.count >= limiteAplicado { return "Activo · cupo completo, evaluando reemplazos" }
        if cartera.saldo < Modelo.presupuestoPaper { return "Activo · saldo PAPER insuficiente" }
        if cartera.ultimaJornadaBot == resultado.fecha { return "Activo · revisando señales y cotizaciones" }
        return "Activo · esperando ejecutar la jornada"
    }

    private var candidatos: ArraySlice<Senal> {
        (resultado?.senales ?? []).filter { $0.pronostico >= umbralAplicado }.prefix(limiteAplicado)
    }

    private var indicadores: some View {
        HStack(spacing: 12) {
            indicador("Posiciones abiertas", String(cartera.posiciones.count))
            indicador("Candidatos", String(candidatos.count))
            indicador("Decisiones auditables", resultado.map { String($0.senales.count) } ?? "—")
            indicador("Umbral", porcentaje(umbralAplicado, signo: false))
        }
    }

    private func indicador(_ etiqueta: String, _ valor: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(etiqueta).font(.callout).foregroundStyle(.secondary)
            Text(valor).font(.system(size: 27, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(tarjeta, in: RoundedRectangle(cornerRadius: 10))
    }

    private func tabla(orden: [Senal]) -> some View {
        let elegidos = Set(candidatos.map(\.par))
        let filas = orden.filter { consulta.isEmpty || $0.par.localizedCaseInsensitiveContains(consulta) }
        return VStack(alignment: .leading, spacing: 9) {
            TextField("Buscar activo", text: $consulta)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 230)
            HStack(spacing: 10) {
                celda("Activo", ancho: 86)
                celda("Pronóstico", ancho: 94)
                celda("Umbral", ancho: 76)
                celda("Decisión", ancho: 105)
                Text("Motivo").frame(maxWidth: .infinity, alignment: .leading)
                celda("Riesgo", ancho: 74)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            if filas.isEmpty { Text("Sin resultados para mostrar.").foregroundStyle(.secondary) }
            LazyVStack(spacing: 0) {
                ForEach(filas) { senal in
                    let compra = elegidos.contains(senal.par)
                    let cupo = senal.pronostico >= umbralAplicado && !compra
                    Button { detalle = senal } label: {
                    HStack(spacing: 10) {
                        celda(String(senal.par.dropLast(4)), ancho: 86).fontWeight(.semibold)
                        celda(porcentaje(senal.pronostico), ancho: 94)
                            .foregroundStyle(senal.pronostico < 0 ? .red : .green)
                            .monospacedDigit()
                        celda(porcentaje(umbralAplicado, signo: false), ancho: 76).foregroundStyle(.secondary)
                        celda(compra ? "Candidata" : "No abrir", ancho: 105)
                        Text(motivo(senal, compra: compra, cupo: cupo))
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        insignia(cupo ? "Limitó" : "Aprobó", color: cupo ? .orange : .green)
                            .frame(width: 74, alignment: .leading)
                    }
                    .font(.callout)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private func motivo(_ senal: Senal, compra: Bool, cupo: Bool) -> String {
        if compra { return "Superó el umbral y tiene cupo." }
        if cupo { return "Se alcanzó el límite de posiciones." }
        if senal.pronostico < 0 { return "El modelo estima un rendimiento negativo." }
        return "El pronóstico queda bajo el umbral."
    }

    private var bitacora: some View {
        bloque("Bitácora de errores") {
            if errores.isEmpty {
                Text("Sin errores registrados en esta sesión.").foregroundStyle(.secondary)
            }
            ForEach(errores) { error in
                VStack(alignment: .leading, spacing: 6) {
                    Text(error.fecha.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                    Text(error.mensaje).foregroundStyle(.orange)

                }
            }
        }
    }

    private func bloque<C: View>(_ titulo: String, @ViewBuilder contenido: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(titulo).font(.headline)
            contenido()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(tarjeta, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.075)) }
    }

    private func insignia(_ texto: String, color: Color) -> some View {
        Text(texto).font(.caption.weight(.semibold))
            .foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func celda(_ texto: String, ancho: CGFloat) -> some View {
        Text(texto).frame(width: ancho, alignment: .leading)
    }

    @State private var umbralAplicado = Modelo.umbralPaperInicial
    @State private var limiteAplicado = Modelo.maxPosiciones

    @MainActor private func ejecutar(mexc: Bool, reutilizar: Bool = false, avanzar: Bool = false, silencioso: Bool = false) async {
        guard !cargando else { return }
        cargando = true
        defer { cargando = false }
        do {
            let cache = reutilizar ? historialVelas : [:]
            let corte = umbralPaper
            let maximo = limite
            let paso = pasoReplay + (avanzar ? 1 : 0)
            let memoria = try? JSONDecoder().decode(Aprendizaje.self, from: mexc ? aprendizajeMEXC : aprendizajeDemo)
            let registro = (try? JSONDecoder().decode(RevisionPronosticos.self,
                            from: mexc ? revisionMEXC : revisionDemo)) ?? RevisionPronosticos()
            let tarea = Task.detached(priority: .userInitiated) {
                let datos = cache.isEmpty ? (mexc ? try await Mercado.descargar() : Mercado.ejemplo(paso: paso)) : cache
                let calculo = try Modelo.evaluar(datos, umbral: corte, maxPosiciones: maximo, memoria: memoria)
                var siguiente = registro
                try siguiente.revisar(mercado: datos, evaluacion: calculo)
                return (datos, calculo, siguiente)
            }
            let (datos, calculo, siguiente) = try await withTaskCancellationHandler {
                try await tarea.value
            } onCancel: {
                tarea.cancel()
            }
            try Task.checkCancellation()
            let carteraCargada = try (reutilizar ? cartera : cargarCartera(mexc: mexc))
            let aprendizaje = try JSONEncoder().encode(calculo.aprendizaje)
            let historialPronosticos = try JSONEncoder().encode(siguiente)
            if mexc {
                aprendizajeMEXC = aprendizaje
                revisionMEXC = historialPronosticos
            } else {
                aprendizajeDemo = aprendizaje
                revisionDemo = historialPronosticos
            }
            revision = siguiente
            if !reutilizar {
                cartera = carteraCargada
                if fuente != "MEXC Spot" || !mexc {
                    cotizaciones = [:]
                    muestrasCotizacionesPaper = []
                    fechaCotizacion = nil
                    falloCotizaciones = nil
                }
            }
            if avanzar { pasoReplay = paso }
            historialVelas = datos
            resultado = calculo
            reproduciendo = false
            jornadaIndice = min(jornadaIndice, max(0, calculo.jornadas.count - 1))
            ultimoCiclo = Date()
            if mexc { falloMercado = nil }
            umbralAplicado = corte
            limiteAplicado = maximo
            let nuevaFuente = mexc ? "MEXC Spot" : "Datos sintéticos"
            if fuente != nuevaFuente { estadoBot = nil }
            fuente = nuevaFuente
            if mexc && !automatico && !reutilizar {
                _ = await actualizarPrecios()
            }
            avisarOportunidades()
            procesarBotPaper()
        } catch {
            guard !Task.isCancelled else { return }
            if falloMercado != error.localizedDescription { errores.insert(Incidente(mensaje: error.localizedDescription), at: 0) }
            if mexc { falloMercado = error.localizedDescription }
            if !silencioso {
                aviso = "Se conservó el análisis anterior. \(error.localizedDescription)"
                seccion = .sistema
            }
        }
    }

    @MainActor private func operar(_ pares: [String], cerrar: Bool = false) async {
        guard !cargando, let resultado else { return }
        guard cerrar || !operacionesPausadas else {
            aviso = "Las compras PAPER están pausadas. Puedes cerrar posiciones abiertas."
            return
        }
        cargando = true
        defer { cargando = false }
        do {
            let precios: [String: Double]
            if fuente == "MEXC Spot" {
                precios = try await Mercado.precios()
                cotizaciones = precios
                fechaCotizacion = Date()
                falloCotizaciones = nil
            } else {
                precios = Dictionary(uniqueKeysWithValues: resultado.senales.map { ($0.par, $0.precio) })
            }
            var copia = cartera
            var completadas = 0
            for par in pares {
                guard let precio = precios[par] else {
                    if pares.count == 1 { throw ErrorProyecto.datos("Sin precio para \(par).") }
                    continue
                }
                if cerrar {
                    try copia.vender(par, precio: precio)
                } else {
                    if pares.count > 1 && copia.posiciones.contains(where: { $0.par == par }) { continue }
                    if pares.count > 1 && (copia.posiciones.count >= limiteAplicado || copia.saldo < Modelo.presupuestoPaper) { break }
                    try copia.comprar(par, precio: precio, presupuesto: Modelo.presupuestoPaper, limite: limiteAplicado,
                                      atr: IndicadoresMercado.atr14(historialVelas[par] ?? [], hasta: (historialVelas[par]?.count ?? 0) - 1))
                }
                completadas += 1
            }
            guard completadas > 0 else { throw ErrorProyecto.datos("No se pudo abrir ninguna posición con el saldo, cupo y precios disponibles.") }
            let datos = try JSONEncoder().encode(copia)
            if fuente == "MEXC Spot" { mexcGuardada = datos } else { demoGuardada = datos }
            cartera = copia
            detalle = nil
            seccion = .operaciones
            vistaCartera = .paper
        } catch {
            detalle = nil
            errores.insert(Incidente(mensaje: error.localizedDescription), at: 0)
            aviso = error.localizedDescription
        }
    }

    private var pantallaCuenta: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Conectar con MEXC", systemImage: "person.crop.circle.badge.checkmark")
                .font(.title2.bold())
            Text("La consulta usa una clave de solo lectura configurada en el servidor PAPER.")
                .foregroundStyle(.secondary)
            Link("Abrir gestión de claves en MEXC", destination: URL(string: "https://www.mexc.com/user/openapi")!)
            if cuenta != nil { Text("Cuenta Spot conectada para consulta").foregroundStyle(.green) }
            if !mensajeCuenta.isEmpty { Text(mensajeCuenta).foregroundStyle(.secondary) }
            HStack {
                Button("Volver a PAPER") { conectar = false }.keyboardShortcut(.cancelAction)
                Spacer()
                if cuenta == nil {
                    Button("Verificar y conectar") { Task { await verificarCuenta() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(enviando)
                } else {
                    Button("Desconectar") {
                        cuenta = nil
                        saldos = []
                        errorSaldoSpot = nil
                        mensajeCuenta = ""
                        ultimoParSpot = nil
                    }.disabled(enviando)
                }
            }
        }.padding(26).frame(width: 460)
    }

    @MainActor private func verificarCuenta() async {
        guard !enviando else { return }
        enviando = true
        defer { enviando = false }
        ProcesoPuentePaper.compartido.iniciar()
        let nueva = CuentaMEXC()
        do {
            saldos = try await nueva.saldos()
            cuenta = nueva
            mensajeCuenta = "Saldo Spot consultado correctamente."
            conectar = false
            seccion = .sistema
        } catch {
            mensajeCuenta = "No se pudo verificar la cuenta. \(error.localizedDescription)"
        }
    }

    private func aprenderConCotizaciones(_ precios: [String: Double], fecha: Date) {
        var red = aprendizajeRapido ?? cargarAprendizajeRapido()
        red.registrar(precios, en: fecha)
        aprendizajeRapido = red
        if ultimoGuardadoRapido.map({ fecha.timeIntervalSince($0) >= 15 }) ?? true {
            guardarAprendizajeRapido()
        }
    }

    private func cargarAprendizajeRapido() -> AprendizajePorCotizacion {
        let guardada = try? JSONDecoder().decode(AprendizajePorCotizacion.Memoria.self, from: memoriaRapida)
        return AprendizajePorCotizacion(memoria: guardada ?? .init())
    }

    private func guardarAprendizajeRapido() {
        guard let memoria = aprendizajeRapido?.memoria, memoria.actualizaciones > 0,
              let datos = try? JSONEncoder().encode(memoria) else { return }
        memoriaRapida = datos
        ultimoGuardadoRapido = Date()
    }

    @MainActor private func actualizarPrecios() async -> Bool {
        let solicitud = Date()
        do {
            let precios = try await Mercado.precios()
            guard !Task.isCancelled, fuente == "MEXC Spot" else { return false }
            if let fechaCotizacion, fechaCotizacion > solicitud { return true }
            let fecha = Date()
            cotizaciones = precios
            fechaCotizacion = fecha
            muestrasCotizacionesPaper.removeAll { fecha.timeIntervalSince($0.fecha) > 120 }
            muestrasCotizacionesPaper.append(.init(fecha: fecha, precios: precios))
            falloCotizaciones = nil
            if automatico, faseEscena == .active { aprenderConCotizaciones(precios, fecha: fecha) }
            registrarObservacion()
            if !cargando {
                avisarOportunidades()
                procesarBotPaper()
            }
            return true
        } catch {
            if !Task.isCancelled, fuente == "MEXC Spot",
               (fechaCotizacion.map { $0 <= solicitud } ?? true) {
                falloCotizaciones = "Cotizaciones de MEXC interrumpidas. Se reintentará automáticamente."
            }
            return false
        }
    }

    private func comprobarEjecucionPaper() {
        var prueba = Cartera()
        let hoy = Modelo.inicioDiaUTC()
        let manana = hoy.addingTimeInterval(86_400)
        let inicial = Senal(par: "QNTUSDT", precio: 100, pronostico: 0.0038)
        let debil = Senal(par: inicial.par, precio: 101, pronostico: -0.01)
        let reemplazo = Senal(par: "ETHUSDT", precio: 80, pronostico: 0.02)
        do {
            let compra = try prueba.ejecutarBot(jornada: hoy, senales: [inicial], precios: [inicial.par: 100],
                                                umbral: Modelo.umbralPaperInicial, limite: 1)
            let sinCompra = try prueba.ejecutarBot(jornada: manana, senales: [reemplazo, debil],
                                                   precios: [inicial.par: 101], umbral: Modelo.umbralPaperInicial, limite: 1)
            let conservada = prueba.posiciones.first?.par == inicial.par && prueba.cerradas.isEmpty
            let precios = [inicial.par: 101.0, reemplazo.par: 80.0]
            let cambio = try prueba.ejecutarBot(jornada: manana, senales: [reemplazo, debil],
                                               precios: precios, umbral: Modelo.umbralPaperInicial, limite: 1)
            let repeticion = try prueba.ejecutarBot(jornada: manana, senales: [reemplazo, debil],
                                                   precios: precios, umbral: Modelo.umbralPaperInicial, limite: 1)
            let guardada = try JSONDecoder().decode(Cartera.self, from: JSONEncoder().encode(prueba))
            if compra.aperturas == 1 && sinCompra.cierres == 0 && conservada &&
                cambio.aperturas == 1 && cambio.cierres == 1 && !repeticion.cambio &&
                guardada.posiciones.first?.par == reemplazo.par && guardada.cerradas.first?.motivo != nil {
                pruebaPaper = "Prueba virtual correcta: abrió, conservó sin reemplazo y después registró el cambio."
            } else {
                pruebaPaper = "La prueba virtual falló. Revisa la conservación, el reemplazo y el historial."
            }
        } catch {
            pruebaPaper = "Error de prueba: \(error.localizedDescription)"
        }
    }

    @MainActor private func procesarBotPaper() {
        guard botPaper, let resultado else { return }
        if operacionesPausadas {
            estadoBot = "Pausa manual activada en Bot."
            return
        }
        let jornada: Date
        let senales: [Senal]
        let precios: [String: Double]
        if fuente == "MEXC Spot" {
            guard falloCotizaciones == nil, let fechaCotizacion,
                  Date().timeIntervalSince(fechaCotizacion) < 120 else {
                estadoBot = "Esperando cotizaciones actuales de MEXC."
                return
            }
            jornada = Modelo.inicioDiaUTC()
            guard resultado.fecha == jornada, falloMercado == nil else {
                estadoBot = "Esperando el pronóstico vigente para evaluar reemplazos."
                return
            }
            senales = resultado.senales
            precios = cotizaciones
        } else {
            jornada = resultado.fecha
            senales = resultado.senales
            precios = Dictionary(uniqueKeysWithValues: senales.map { ($0.par, $0.precio) })
        }
        do {
            let anterior = cartera
            var copia = anterior
            let ciclo = try copia.ejecutarBot(jornada: jornada, senales: senales, precios: precios,
                                             umbral: umbralAplicado, limite: limiteAplicado)
            guard ciclo.cambio else {
                if fuente == "MEXC Spot" {
                    estadoBot = motivoSinAperturasPaper(senales: senales, precios: precios, jornada: jornada)
                }
                return
            }
            let datos = try JSONEncoder().encode(copia)
            if fuente == "MEXC Spot" { mexcGuardada = datos } else { demoGuardada = datos }
            cartera = copia
            if fuente == "MEXC Spot" {
                let mensajes = PuenteSenales.cambios(anterior: anterior, actual: copia, precios: precios)
                if !mensajes.isEmpty { Task { await PuenteSenales.compartido.publicar(mensajes) } }
            }
            estadoBot = ciclo.aperturas == 0 && ciclo.cierres == 0 && fuente == "MEXC Spot"
                ? motivoSinAperturasPaper(senales: senales, precios: precios, jornada: jornada)
                : "Última ejecución · \(ciclo.aperturas) aperturas · \(ciclo.cierres) cierres"
        } catch {
            estadoBot = error.localizedDescription
        }
    }

    private func motivoSinAperturasPaper(senales: [Senal], precios: [String: Double], jornada: Date) -> String {
        let candidatas = senales.filter { $0.pronostico >= umbralAplicado }
        guard !candidatas.isEmpty else { return "Ninguna señal supera el umbral PAPER." }
        let abiertas = Set(cartera.posiciones.map(\.par))
        let nuevas = candidatas.filter { !abiertas.contains($0.par) }
        guard !nuevas.isEmpty else {
            let pares = candidatas.map(\.par).joined(separator: ", ")
            return "Las señales que superan el umbral ya tienen una posición abierta: \(pares)."
        }
        let compradas = Set(cartera.posiciones.filter { $0.jornadaBot == jornada }.map(\.par)
                            + cartera.cerradas.compactMap { $0.posicion?.jornadaBot == jornada ? $0.par : nil })
        let disponibles = nuevas.filter { !compradas.contains($0.par) }
        guard !disponibles.isEmpty, compradas.count < limiteAplicado else {
            return "Las señales nuevas ya se operaron hoy o se alcanzó el límite diario."
        }
        guard disponibles.contains(where: { (precios[$0.par] ?? 0) > 0 }) else {
            return "Las señales nuevas todavía no tienen una cotización válida."
        }
        return "El cupo, saldo o tamaño de riesgo impiden abrir o reemplazar posiciones."
    }

    private var mercadoConCotizaciones: Bool {
        guard fuente == "MEXC Spot", falloCotizaciones == nil, let fechaCotizacion else { return false }
        return Date().timeIntervalSince(fechaCotizacion) < 5
    }

    @State private var parGraficaMercado = "BTCUSDT"

    private var pantallaMercado: some View {
        let enVivo = mercadoConCotizaciones
        let senales = resultado?.senales ?? []
        let cotizacionAnterior = muestrasCotizacionesPaper.dropLast().last.flatMap { anterior in
            guard let fechaCotizacion, fechaCotizacion.timeIntervalSince(anterior.fecha) <= 5 else { return nil as MuestraCotizacionesPaper? }
            return anterior
        }
        let anterior = enVivo ? cotizacionAnterior?.precios ?? [:] : [:]
        let cambios = senales.compactMap { senal -> (senal: Senal, cambio: Double)? in
            guard let cambio = cambioMercado(senal.par, enVivo: enVivo) else { return nil }
            return (senal, cambio)
        }
        return VStack(alignment: .leading, spacing: 16) {
            graficasMercado(enVivo: enVivo)
            HStack(alignment: .top) {
                destacadosMercado(suben: true, cambios: cambios)
                destacadosMercado(suben: false, cambios: cambios)
            }
            bloque("Precios en USDT") {
                if enVivo, let fechaCotizacion {
                    LabeledContent("MEXC Spot · Última consulta",
                                   value: fechaCotizacion.formatted(date: .omitted, time: .standard))
                    Text("Consulta cada segundo cuando MEXC responde. La variación diaria se mide desde el último cierre UTC.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(fuente == "MEXC Spot" ? "Cotizaciones sin actualizar. Se muestran los últimos cierres diarios."
                         : "Cierres de la fuente mostrada mientras se cargan las cotizaciones de MEXC Spot.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField("Buscar par", text: $consulta).textFieldStyle(.roundedBorder)
                HStack {
                    Text("Par")
                    Spacer()
                    Text("Precio").frame(width: 145, alignment: .trailing)
                    Text("Δ consulta").frame(width: 100, alignment: .trailing)
                    Text(enVivo ? "Desde cierre UTC" : "Entre cierres").frame(width: 125, alignment: .trailing)
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(senales.filter { consulta.isEmpty || $0.par.localizedCaseInsensitiveContains(consulta) }
                    .sorted { $0.par < $1.par }) { senal in
                    let actual = enVivo ? cotizaciones[senal.par] : nil
                    let previo = anterior[senal.par]
                    let cambioConsulta = actual.flatMap { precio in previo.map { precio / $0 - 1 } }
                    Button { detalle = senal } label: {
                        HStack {
                            Text(senal.par).font(.headline)
                            Spacer()
                            Text(precioTexto(actual ?? senal.precio)).monospacedDigit()
                                .foregroundStyle(actual == nil ? Color.secondary : Color.primary)
                                .frame(width: 145, alignment: .trailing)
                            porcentajeMercado(cambioConsulta, ancho: 100, decimales: 5)
                            porcentajeMercado(cambioMercado(senal.par, enVivo: enVivo), ancho: 125, decimales: 3)
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private func graficasMercado(enVivo: Bool) -> some View {
        let par = parGraficaMercado
        let precio = enVivo ? cotizaciones[par] : nil
        return bloque("Gráficas de criptomonedas") {
            Picker("Par", selection: $parGraficaMercado) {
                ForEach(Mercado.pares, id: \.self) { par in
                    Text(par).tag(par)
                }
            }.frame(maxWidth: 280, alignment: .leading)
            MonitorCotizacionesPaper(par: par, muestras: muestrasCotizacionesPaper,
                                     cotizacionActual: precio, posicion: nil, color: acento)
            Divider()
            GraficaMercadoPaper(par: par, velas: historialVelas[par] ?? [], cartera: nil,
                                precioActual: nil, fechaPrecio: nil, fuente: fuente, color: acento)
                .id(par)
        }
    }

    private func cambioMercado(_ par: String, enVivo: Bool) -> Double? {
        guard let velas = historialVelas[par], let cierre = velas.last?.cierre else { return nil }
        if enVivo {
            return cotizaciones[par].map { $0 / cierre - 1 }
        }
        guard velas.count >= 2 else { return nil }
        return cierre / velas[velas.count - 2].cierre - 1
    }

    private func porcentajeMercado(_ cambio: Double?, ancho: CGFloat, decimales: Int) -> some View {
        Text(cambio.map { valor in
            (valor > 0 ? "+" : "") + valor.formatted(.percent.precision(.fractionLength(decimales)))
        } ?? "—")
        .monospacedDigit()
        .foregroundStyle((cambio ?? 0) > 0 ? Color.green : (cambio ?? 0) < 0 ? Color.red : Color.secondary)
        .frame(width: ancho, alignment: .trailing)
    }

    private func destacadosMercado(suben: Bool, cambios: [(senal: Senal, cambio: Double)]) -> some View {
        let color: Color = suben ? .green : .red
        let ranking = cambios.filter { suben ? $0.cambio > 0 : $0.cambio < 0 }
            .sorted { suben ? $0.cambio > $1.cambio : $0.cambio < $1.cambio }
        return bloque(suben ? "Mayores alzas" : "Mayores bajas") {
            if ranking.isEmpty { Text("Sin activos en este grupo").foregroundStyle(.secondary) }
            ForEach(Array(ranking.prefix(3)), id: \.senal.id) { fila in
                Button { detalle = fila.senal } label: {
                    LabeledContent(fila.senal.par, value: porcentaje(fila.cambio))
                        .foregroundStyle(color)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func maximaCaida(_ curva: [PuntoCapital]) -> Double {
        var maximo = Modelo.capitalInicial
        var caida = 0.0
        for punto in curva {
            maximo = max(maximo, punto.saldo)
            caida = max(caida, 1 - punto.saldo / maximo)
        }
        return caida
    }

    private func precioTexto(_ valor: Double) -> String {
        valor.formatted(.number.precision(.significantDigits(1...9))) + " USDT"
    }

    private func ficha(_ par: String, senal: Senal?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(par).font(.title2.bold())
            if let senal {
                LabeledContent(cotizaciones[par] == nil ? "Último cierre diario" : "Última cotización consultada", value: precioTexto(cotizaciones[par] ?? senal.precio))
                LabeledContent("Pronóstico diario", value: porcentaje(senal.pronostico))
                let abierta = cartera.posiciones.contains(where: { $0.par == par })
                Button(abierta ? "Cerrar posición virtual" : "Compra manual PAPER · 250 USDT") {
                    Task { await operar([par], cerrar: abierta) }
                }.buttonStyle(.borderedProminent).disabled(cargando)
            } else {
                Text("Pronóstico pendiente").foregroundStyle(.secondary)
            }
            GraficaMercadoPaper(par: par, velas: historialVelas[par] ?? [], cartera: cartera,
                                precioActual: cotizacionVigentePaper(par), fechaPrecio: fechaCotizacion,
                                fuente: fuente, color: acento)
        }
    }

    @State private var parGraficaPaper = "BTCUSDT"

    private func cotizacionVigentePaper(_ par: String) -> Double? {
        guard falloCotizaciones == nil, let fechaCotizacion,
              Date().timeIntervalSince(fechaCotizacion) < 120 else { return nil }
        return cotizaciones[par]
    }

    private func decisionesMercadoPaper() -> [DecisionMercadoPaper] {
        guard fuente == "MEXC Spot", falloMercado == nil, falloCotizaciones == nil,
              let resultado, let fechaCotizacion, Date().timeIntervalSince(fechaCotizacion) < 10,
              resultado.fecha == Modelo.inicioDiaUTC() else { return [] }
        let jornada = resultado.fecha
        var proyeccion = cartera
        _ = try? proyeccion.ejecutarBot(jornada: jornada, senales: resultado.senales, precios: cotizaciones,
                                      umbral: umbralAplicado, limite: limiteAplicado)
        let cantidadOriginal = cartera.cerradas.count
        let ventas = proyeccion.cerradas.prefix(max(0, proyeccion.cerradas.count - cantidadOriginal))
        return resultado.senales.compactMap { senal in
            guard let precio = cotizaciones[senal.par] else { return nil }
            let abierta = cartera.posiciones.first { $0.par == senal.par }
            if let cierre = ventas.first(where: { $0.par == senal.par }) {
                return .init(par: senal.par, accion: .vender, motivo: cierre.motivo ?? "Cierre propuesto por el bot PAPER.",
                             referencia: precio, unidades: abierta?.unidades, presupuesto: nil)
            }
            if let nueva = proyeccion.posiciones.first(where: { $0.par == senal.par && $0.fecha != abierta?.fecha }) {
                return .init(par: senal.par, accion: .comprar, motivo: "Señal elegible para abrir una posición PAPER.",
                             referencia: precio, unidades: nueva.unidades, presupuesto: nueva.costo)
            }
            if let abierta {
                let motivo = senal.pronostico >= umbralAplicado
                    ? "El pronóstico favorece la compra, pero PAPER ya tiene esta posición."
                    : "Pronóstico bajo el umbral. La estrategia espera un reemplazo elegible para cerrar."
                return .init(par: senal.par, accion: .mantener, motivo: motivo,
                             referencia: precio, unidades: abierta.unidades, presupuesto: nil)
            }
            let motivo = senal.pronostico >= umbralAplicado
                ? "La señal supera el umbral, pero queda fuera por cupo, saldo o una compra previa de hoy."
                : "Pronóstico por debajo del umbral de compra PAPER."
            return .init(par: senal.par, accion: .mantener, motivo: motivo,
                         referencia: precio, unidades: nil, presupuesto: nil)
        }
    }

    private func evidenciaPaper(_ decision: DecisionMercadoPaper) -> EvidenciaSignalPaper? {
        guard let senal = resultado?.senales.first(where: { $0.par == decision.par }),
              let precio = decision.referencia else { return nil }
        return EvidenciaSignalPaper.revisar(senal: senal, velas: historialVelas[decision.par] ?? [],
                                           precio: precio, umbral: umbralAplicado,
                                           permiteCompra: decision.accion == .comprar, motivo: decision.motivo)
    }

    private var graficaOperacionesPaper: some View {
        bloque("Mercado y operaciones PAPER") {
            Picker("Par", selection: $parGraficaPaper) {
                ForEach(Mercado.pares.sorted(), id: \.self) { par in Text(par).tag(par) }
            }.frame(maxWidth: 280)
            let decisiones = decisionesMercadoPaper()
            if let decision = decisiones.first(where: { $0.par == parGraficaPaper }) {
                TarjetaDecisionMercadoPaper(decision: decision, evidencia: evidenciaPaper(decision))
            } else {
                Text("La señal requiere un pronóstico vigente y una cotización reciente de MEXC.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            MonitorCotizacionesPaper(par: parGraficaPaper, muestras: muestrasCotizacionesPaper,
                                      cotizacionActual: cotizacionVigentePaper(parGraficaPaper),
                                      posicion: cartera.posiciones.first { $0.par == parGraficaPaper }, color: acento)
            Divider()
            GraficaMercadoPaper(par: parGraficaPaper, velas: historialVelas[parGraficaPaper] ?? [], cartera: cartera,
                                precioActual: cotizacionVigentePaper(parGraficaPaper), fechaPrecio: fechaCotizacion,
                                fuente: fuente, color: acento)
                .id(parGraficaPaper)
        }
    }

    private var preciosPaper: [String: Double] {
        var precios = historialVelas.compactMapValues { $0.last?.cierre }
        if falloCotizaciones == nil, let fechaCotizacion, Date().timeIntervalSince(fechaCotizacion) < 120 {
            precios.merge(cotizaciones) { _, cotizacion in cotizacion }
        }
        return precios
    }

    private func cargarCartera(mexc: Bool) throws -> Cartera {
        let datos = mexc ? mexcGuardada : demoGuardada
        if datos.isEmpty { return Cartera() }
        do {
            return try JSONDecoder().decode(Cartera.self, from: datos)
        } catch {
            let nombre = mexc ? "MEXC" : "Ejemplo"
            throw ErrorProyecto.datos("No se pudo leer la cartera PAPER de \(nombre). Se conservaron los datos guardados.")
        }
    }

    private var historialPaper: some View {
        let fuentes = [(nombre: "Ejemplo", mexc: false), (nombre: "MEXC PAPER", mexc: true)]
        let guardadas = fuentes.compactMap { origen -> (fuente: String, cartera: Cartera)? in
            let activa = fuente == (origen.mexc ? "MEXC Spot" : "Datos sintéticos")
            guard let registro = activa ? cartera : (try? cargarCartera(mexc: origen.mexc)) else { return nil }
            return (origen.nombre, registro)
        }
        return bloque("Historial de operaciones PAPER") {
            MovimientosPaper(carteras: guardadas)
            if guardadas.count != fuentes.count {
                Text("Una cartera guardada está temporalmente fuera de lectura. Sus datos se conservaron.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func iniciarEjemploPaper() async {
        guard !cargando else { return }
        automatico = false
        botPaper = true
        operacionesPausadas = false
        await ejecutar(mexc: false)
    }

    private var operacionesPaper: some View {
        VStack(alignment: .leading, spacing: 16) {
            if vistaCartera == .paper {
                bloque("Cuenta MEXC Demo") { SaldoMEXCDemoEnCartera() }
                if fuente == "MEXC Spot" {
                    Button("Fijar saldo PAPER en 50,000 USDT", systemImage: "banknote") {
                        ajustarSaldoPaperMEXC()
                    }.disabled(cargando || cartera.saldo == 50_000)
                }
                RendimientoPaper(cartera: cartera, precios: preciosPaper, fondo: tarjeta)
            }
            Picker("Cartera", selection: $vistaCartera) {
                ForEach(VistaCartera.allCases) { vista in
                    Text(vista.rawValue).tag(vista)
                }
            }.pickerStyle(.segmented).frame(maxWidth: 440)
            if vistaCartera == .paper {
                Button("Ver saldo e historial de MEXC Demo", systemImage: "rectangle.on.rectangle") {
                    mostrarMEXCDemo = true
                }
                bloque("Seguimiento del puente") { PanelPuentePaper() }
                estadoOperacionesPaper
                graficaOperacionesPaper
                historialPaper
                registroPaper(cartera, nombre: fuente, precios: preciosPaper, activa: resultado != nil)
            } else {
                carteraSpot
            }
        }
    }

    private func ajustarSaldoPaperMEXC() {
        guard fuente == "MEXC Spot", !cargando else { return }
        do {
            var actualizada = cartera
            actualizada.saldo = 50_000
            actualizada.control = nil
            let datos = try JSONEncoder().encode(actualizada)
            mexcGuardada = datos
            cartera = actualizada
        } catch {
            aviso = "No se pudo guardar el saldo de Cartera PAPER."
        }
    }

    private func configurarBloqueoPaper(rearmar: Bool) {
        do {
            var copia = cartera
            if rearmar { copia.rearmarRiesgo() }
            else { copia.bloqueo = "Bloqueo manual de entradas PAPER" }
            let datos = try JSONEncoder().encode(copia)
            if fuente == "MEXC Spot" { mexcGuardada = datos } else { demoGuardada = datos }
            cartera = copia
        } catch {
            aviso = "No se pudo guardar el control de riesgo PAPER."
        }
    }

    private var estadoOperacionesPaper: some View {
        bloque("Bot PAPER · \(fuente)") {
            Text(estadoPaper).font(.subheadline)
            HStack {
                if cartera.bloqueo == nil {
                    Button("Bloquear nuevas compras PAPER", systemImage: "stop.circle") {
                        configurarBloqueoPaper(rearmar: false)
                    }
                } else {
                    Button("Rearmar riesgo PAPER", systemImage: "arrow.clockwise") {
                        configurarBloqueoPaper(rearmar: true)
                    }
                }
            }.disabled(cargando)
            if let estadoBot { Text(estadoBot).font(.caption).foregroundStyle(.secondary) }
            let decisiones = decisionesMercadoPaper()
            let accionables = decisiones.filter { $0.accion != .mantener }
            if fuente == "MEXC Spot" {
                let aperturas = cartera.posiciones.filter { $0.jornadaBot == Modelo.inicioDiaUTC() }
                let cierres = cartera.cerradas.filter {
                    $0.motivo?.hasPrefix("Señal por debajo del umbral.") == true
                        && Modelo.inicioDiaUTC($0.fecha) == Modelo.inicioDiaUTC()
                }
                if !aperturas.isEmpty || !cierres.isEmpty {
                    Text("Operaciones del bot en la jornada UTC").font(.headline)
                    ForEach(aperturas) { posicion in
                        TarjetaDecisionMercadoPaper(decision: .init(par: posicion.par, accion: .comprar,
                            motivo: "Compra simulada registrada a las \(posicion.fecha.formatted(date: .omitted, time: .standard)).",
                            referencia: posicion.entrada, unidades: posicion.unidades, presupuesto: posicion.costo))
                    }
                    ForEach(cierres) { cierre in
                        TarjetaDecisionMercadoPaper(decision: .init(par: cierre.par, accion: .vender,
                            motivo: "Venta simulada registrada a las \(cierre.fecha.formatted(date: .omitted, time: .standard)).",
                            referencia: cierre.precioSalida, unidades: cierre.posicion?.unidades, presupuesto: nil))
                    }
                }
            }
            if !accionables.isEmpty {
                Text("Entradas y salidas que evalúa PAPER").font(.headline)
                ForEach(accionables) { TarjetaDecisionMercadoPaper(decision: $0) }
            }

            if let mejor = resultado?.senales.first {
                LabeledContent("Mejor señal · \(mejor.par)", value: porcentaje(mejor.pronostico))
                LabeledContent("Umbral PAPER aplicado", value: porcentaje(umbralAplicado, signo: false))
                if mejor.pronostico < umbralAplicado {
                    Button("Ver umbral en Estrategia") { seccion = .estrategia }
                }
            }
            if fuente != "Datos sintéticos" || !botPaper || operacionesPausadas {
                Button("Iniciar bot con datos de ejemplo", systemImage: "play.circle") {
                    Task { await iniciarEjemploPaper() }
                }.disabled(cargando)
            }
        }
    }

    private var carteraSpot: some View {
        bloque("Saldo real en MEXC Spot") {
            if cuenta == nil {
                Button("Conectar cuenta MEXC", systemImage: "person.crop.circle") { conectar = true }
            } else {
                let usdt = saldos.first { $0.asset == "USDT" }
                LabeledContent("USDT libres", value: usdt?.free ?? "0")
                ForEach(saldos.filter {
                    $0.asset != "USDT" && (Decimal(string: $0.free, locale: Locale(identifier: "en_US_POSIX")) ?? 0) > 0
                }) { saldo in
                    LabeledContent(saldo.asset, value: saldo.free)
                }
                LabeledContent("Ejecución de órdenes", value: "Solo PAPER")
                if let errorSaldoSpot {
                    Text(errorSaldoSpot).font(.caption).foregroundStyle(.orange)
                }
                Button("Actualizar saldos", systemImage: "arrow.clockwise") {
                    Task { await actualizarSaldosSpot() }
                }.disabled(consultandoSaldoSpot)
                Button("Administrar cuenta Spot") { seccion = .sistema }
                if let cuenta {
                    Divider()
                    Text("Movimientos de MEXC Spot").font(.headline)
                    MovimientosSpot(cuenta: cuenta, parInicial: ultimoParSpot, recargaOrden: recargaOrdenSpot)
                        .id(cuenta.identificador)
                    Divider()
                    Text("Órdenes en MEXC Spot").font(.headline)
                    HistorialSpot(cuenta: cuenta, parInicial: ultimoParSpot, recargaOrden: recargaOrdenSpot)
                        .id(cuenta.identificador)
                }
            }
        }
        .task(id: cuenta?.identificador) { await actualizarSaldosSpot() }
    }

    private func actualizarSaldosSpot() async {
        guard !consultandoSaldoSpot, let cuenta else { return }
        consultandoSaldoSpot = true
        defer { consultandoSaldoSpot = false }
        do {
            let saldosNuevos = try await cuenta.saldos()
            guard !Task.isCancelled, self.cuenta?.identificador == cuenta.identificador else { return }
            saldos = saldosNuevos
            errorSaldoSpot = nil
        } catch {
            guard !Task.isCancelled, self.cuenta?.identificador == cuenta.identificador else { return }
            errorSaldoSpot = error.localizedDescription
        }
    }

    @ViewBuilder private func registroPaper(_ seleccionada: Cartera, nombre: String,
                                            precios: [String: Double], activa: Bool) -> some View {
        if !seleccionada.cerradas.isEmpty {
            bloque("Resultado acumulado por cierre") {
                GraficaCierresPaper(cierres: seleccionada.cerradas, color: acento)
            }
        }
        bloque("Posiciones · \(nombre)") {
            if seleccionada.posiciones.isEmpty {
                Text("Las posiciones abiertas por el bot o desde Mercado y Radar aparecen aquí.").foregroundStyle(.secondary)
            }
            ForEach(seleccionada.posiciones) { pos in
                HStack {
                    VStack(alignment: .leading) {
                        Text(pos.par).font(.headline)
                        Text("Entrada \(precioTexto(pos.entrada)) · \(dinero(pos.costo)) asignados").foregroundStyle(.secondary)
                        Text("SL \(precioTexto(pos.plan.stopLoss)) · TP \(precioTexto(pos.plan.takeProfit)) · Riesgo estimado \(dinero(pos.plan.riesgoNeto))")
                            .font(.caption).foregroundStyle(.secondary)
                        if let precio = precios[pos.par] {
                            let neto = pos.liquidacion(a: precio) - pos.costo
                            Text("Resultado estimado: \(dinero(neto))")
                                .foregroundStyle(neto >= 0 ? .green : .orange)
                        } else {
                            Text("Cotización pendiente").foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if activa {
                        Button("Cerrar en PAPER") { Task { await operar([pos.par], cerrar: true) } }.disabled(cargando)
                    }
                }
                Divider()
            }
        }
    }

    private var estadoEntrenamiento: String {
        if cargando { return "Procesando la jornada" }
        if fuente == "Datos sintéticos" {
            if automatico && falloMercado == nil { return "Buscando datos de MEXC" }
            return "Una jornada de ejemplo aproximadamente cada 45 s"
        }
        if !automatico { return "Actualización automática de MEXC desactivada" }
        if falloMercado != nil || resultado?.fecha != Modelo.inicioDiaUTC() {
            return "Esperando las velas cerradas de MEXC"
        }
        let siguienteCierre = Modelo.inicioDiaUTC().addingTimeInterval(86_400)
        return "Próximo cierre diario: " + siguienteCierre.formatted(date: .abbreviated, time: .shortened)
    }

    private var aprendizajeCotizaciones: some View {
        bloque("Aprendizaje por cotización") {
            if fuente != "MEXC Spot" || !automatico {
                Text("Esperando cotizaciones automáticas de MEXC.").foregroundStyle(.secondary)
            } else if let falloCotizaciones {
                Text(falloCotizaciones).foregroundStyle(.secondary)
            } else if let memoria = aprendizajeRapido?.memoria {
                LabeledContent("Ajustes de la red", value: String(memoria.actualizaciones))
                LabeledContent("Pronósticos evaluados", value: String(memoria.evaluados))
                if let error = memoria.errorMedio, let referencia = memoria.errorSinCambio {
                    LabeledContent("Error reciente · pb", value: error.formatted(.number.precision(.fractionLength(3))))
                    LabeledContent("Referencia sin cambio · pb", value: referencia.formatted(.number.precision(.fractionLength(3))))
                }
                if let ultima = memoria.ultimoAjuste {
                    LabeledContent("Último ajuste", value: ultima.formatted(date: .omitted, time: .standard))
                } else {
                    Text("Reuniendo cotizaciones consecutivas.").foregroundStyle(.secondary)
                }
            } else {
                Text("Reuniendo cotizaciones consecutivas.").foregroundStyle(.secondary)
            }
        }
    }

    private var aprendizajeNeuronal: some View {
        bloque("Aprendizaje de la red") {
            LabeledContent("Entrenamiento automático", value: estadoEntrenamiento)
            if let ultimoCiclo {
                LabeledContent("Último entrenamiento", value: ultimoCiclo.formatted(date: .abbreviated, time: .shortened))
            }
            Button("Reentrenar ahora", systemImage: "brain.head.profile") {
                Task { await ejecutar(mexc: fuente == "MEXC Spot", reutilizar: !historialVelas.isEmpty) }
            }.disabled(cargando)
            if cargando { ProgressView("Procesando datos…") }
            if let resultado {
                LabeledContent("Fuente", value: fuente)
                LabeledContent("Neuronas del modelo histórico", value: String(resultado.aprendizaje.red.neuronas))
                if resultado.neuronasAgregadas > 0 {
                    Text("Se añadieron \(resultado.neuronasAgregadas) ramitas tras mejorar la validación.")
                }
                GraficaValidacion(perdidas: resultado.perdidaValidacion,
                                  mejorEpoca: resultado.epoca, color: acento)
                LabeledContent("Sesiones de entrenamiento", value: String(resultado.aprendizaje.sesiones))
                LabeledContent("MSE de validación antes (pp²)",
                               value: (resultado.mseInicial * 10_000).formatted(.number.precision(.fractionLength(4))))
                LabeledContent("MSE de validación después (pp²)",
                               value: (pow(resultado.rmseValidacion, 2) * 10_000).formatted(.number.precision(.fractionLength(4))))
                Text(resultado.epoca == 0
                     ? "Esta sesión conservó los pesos de partida porque el error de validación no bajó."
                     : "Se guardaron los pesos de la mejor época para continuar en la siguiente sesión.")
                    .foregroundStyle(.secondary)
            } else {
                Text(cargando ? "Entrenando con datos históricos…" : "El historial de aprendizaje aparecerá al terminar el primer análisis.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func lecturaCerebro(_ par: String) -> RedNeuronal.Lectura? {
        guard let modelo = revision.aprendizaje ?? resultado?.aprendizaje,
              let serie = historialVelas[par], serie.count > 20,
              modelo.medias.count == 22, modelo.escalas.count == 22 else { return nil }
        let datos = Modelo.rasgos(serie, indice: serie.count - 1)
        let entradas = [1.0] + datos.indices.map {
            min(8, max(-8, (datos[$0] - modelo.medias[$0]) / modelo.escalas[$0]))
        }
        return modelo.red.lectura(entradas)
    }

    @State private var verIris = false

    private var cerebro: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Vista de Cerebro", selection: $verIris) {
                Text("Red de mercado").tag(false)
                Text("Laboratorio Iris").tag(true)
            }.pickerStyle(.segmented).frame(width: 300)
            if verIris {
                LaboratorioIris()
            } else {
                cerebroTodosLosPares
            }
        }
    }

    private var cerebroTodosLosPares: some View {
        let decisiones = Dictionary(uniqueKeysWithValues: decisionesMercadoPaper().map { ($0.par, $0) })
        let senales = Dictionary(uniqueKeysWithValues: (resultado?.senales ?? []).map { ($0.par, $0.pronostico) })
        let enVivo = mercadoConCotizaciones
        let filas = Mercado.pares.map { par in
            RedMercadoCompleta.Fila(par: par, precio: enVivo ? cotizaciones[par] : nil,
                                    diaria: lecturaCerebro(par),
                                    rapida: enVivo ? aprendizajeRapido?.lectura(par: par) : nil,
                                    pronostico: senales[par], decision: decisiones[par])
        }
        return RedMercadoCompleta(filas: filas, fuente: fuente, fecha: enVivo ? fechaCotizacion : nil,
                                  aprendizaje: AnyView(aprendizajeCerebro))
    }

    private var aprendizajeCerebro: some View {
        bloque("Machine learning") {
            Text("La red diaria aprende con velas históricas y se evalúa con datos de validación. La red por cotización aprende con los cambios de precio que recibe de MEXC.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 18) {
                aprendizajeNeuronal.frame(maxWidth: .infinity, alignment: .topLeading)
                aprendizajeCotizaciones.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var panelReplay: some View {
        bloque("Replay de mercado · PAPER") {
            if let jornada {
                Toggle("Usar replay en Radar y Auditoría", isOn: $replayActivo)
                    .onChange(of: replayActivo) { _, activo in if !activo { reproduciendo = false } }
                Picker("Jornada de prueba UTC", selection: $jornadaIndice) {
                    ForEach(Array((resultado?.jornadas ?? []).enumerated()), id: \.offset) { indice, dia in
                        Text(String(dia.fecha.ISO8601Format().prefix(10))).tag(indice)
                    }
                }
                HStack {
                    Button(reproduciendo ? "Pausar" : "Reproducir", systemImage: reproduciendo ? "pause.fill" : "play.fill") {
                        if !reproduciendo && jornadaIndice == (resultado?.jornadas.count ?? 1) - 1 { jornadaIndice = 0 }
                        replayActivo = true
                        reproduciendo.toggle()
                    }
                    Button("Siguiente día") {
                        replayActivo = true
                        jornadaIndice += 1
                    }.disabled(jornadaIndice + 1 >= (resultado?.jornadas.count ?? 0))
                    Button("Ver Radar") { replayActivo = true; seccion = .radar }
                }
                if let patrimonio = jornada.patrimonio {
                    LabeledContent("Patrimonio virtual al cierre", value: dinero(patrimonio))
                }
                if !jornada.decisiones.contains(where: \.aprobada) {
                    Text("El Bot permaneció en efectivo.").foregroundStyle(.secondary)
                }
                listaDecisiones(jornada)
            } else {
                Text("Esperando el análisis histórico.").foregroundStyle(.secondary)
            }
        }
    }

    private func listaDecisiones(_ dia: JornadaBot) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(dia.decisiones) { decision in
                Button { decisionAbierta = decision } label: {
                    HStack {
                        Text(decision.par).font(.callout.monospaced())
                        Spacer()
                        Text(decision.aprobada ? "Compra candidata" : "Efectivo")
                            .foregroundStyle(decision.aprobada ? Color.green : Color.secondary)
                        Text(porcentaje(decision.pronostico)).monospacedDigit()
                            .frame(width: 85, alignment: .trailing)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        }
    }

    private func registrarObservacion() {
        guard observar, automatico, fuente == "MEXC Spot", falloMercado == nil, falloCotizaciones == nil,
              let resultado, let fechaCotizacion,
              Date().timeIntervalSince(fechaCotizacion) < 120,
              !observadas.contains(where: { $0.fecha == resultado.fecha }) else { return }
        let elegidas = Set(candidatos.map(\.par))
        let decisiones = resultado.senales.map { senal in
            DecisionBot(par: senal.par, precio: senal.precio, pronostico: senal.pronostico,
                        motivo: Modelo.motivo(pronostico: senal.pronostico, umbral: umbralAplicado, elegida: elegidas.contains(senal.par)),
                        apertura: nil, cierre: nil, neto: nil)
        }
        let registro = JornadaBot(fecha: resultado.fecha, decisiones: decisiones, patrimonio: nil, umbral: umbralAplicado, cupo: limiteAplicado)
        if let datos = try? JSONEncoder().encode(observadas + [registro]) { observacionGuardada = datos }
    }

    private func exportarExperimento() {
        guard let resultado else { return }
        let informe = InformeExperimento(modelo: "Orbita MLP · 22/\(resultado.aprendizaje.red.neuronas)/1", fuente: fuente,
                             generadoUTC: Date(), umbral: umbralAplicado, cupo: limiteAplicado,
                             costoPorLado: Modelo.costoPorLado, particiones: resultado.particiones, epoca: resultado.epoca,
                             metricas: ["mae": resultado.mae, "rmse": resultado.rmse,
                                        "rmseLineal": resultado.rmseLineal, "rmseCero": resultado.rmseCero,
                                        "capitalFinal": resultado.capitalFinal, "caidaMaxima": maximaCaida(resultado.curva)],
                             velasPorPar: historialVelas, replay: resultado.jornadas, observacionMEXC: observadas)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            archivo = ArchivoExperimento(datos: try encoder.encode(informe))
            exportando = true
        } catch {
            aviso = error.localizedDescription
        }
    }

    private func fecha(_ ms: Int64) -> String {
        Date(timeIntervalSince1970: Double(ms) / 1000).ISO8601Format().prefix(10).description
    }

    private func dinero(_ valor: Double) -> String {
        valor.formatted(.number.precision(.fractionLength(2))) + " USDT"
    }

    private func porcentaje(_ valor: Double, signo: Bool = true) -> String {
        (signo && valor > 0 ? "+" : "") + valor.formatted(.percent.precision(.fractionLength(3)))
    }
}
