import SwiftUI
import WebKit

struct MEXCDemoWeb: View {
    static let inicio = URL(string: "https://futures.testnet.mexc.com/futures/BTC_USDT")!

    @Environment(\.dismiss) private var cerrar
    @State private var error: String?
    @State private var recarga = 0
    @State private var usarSafari = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text("MEXC Demo").font(.headline)
                Spacer()
                Toggle("Leer desde Safari", isOn: $usarSafari).toggleStyle(.switch)
                if !usarSafari {
                    Button("Recargar", systemImage: "arrow.clockwise") { recarga += 1 }
                    Link("Abrir en navegador", destination: Self.inicio)
                }
                Button("Cerrar") { cerrar() }.keyboardShortcut(.cancelAction)
            }
            if usarSafari {
                MEXCDemoSafari()
                Spacer(minLength: 0)
            } else {
                Text("Inicia sesión en la página oficial. Consulta el saldo en Assets y tus movimientos en Order & Trade History.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
                PaginaMEXCDemo(error: $error, recarga: recarga)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .frame(minWidth: 760, idealWidth: 1_120, minHeight: 610, idealHeight: 780)
    }
}

private struct PaginaMEXCDemo: NSViewRepresentable {
    @Binding var error: String?
    let recarga: Int

    func makeCoordinator() -> Navegacion { Navegacion(error: $error, recarga: recarga) }

    func makeNSView(context: Context) -> WKWebView {
        let configuracion = WKWebViewConfiguration()
        configuracion.websiteDataStore = .default()
        let pagina = WKWebView(frame: .zero, configuration: configuracion)
        pagina.navigationDelegate = context.coordinator
        pagina.uiDelegate = context.coordinator
        pagina.load(URLRequest(url: MEXCDemoWeb.inicio))
        return pagina
    }

    func updateNSView(_ pagina: WKWebView, context: Context) {
        guard context.coordinator.recarga != recarga else { return }
        context.coordinator.recarga = recarga
        if pagina.url == nil {
            pagina.load(URLRequest(url: MEXCDemoWeb.inicio))
        } else {
            pagina.reload()
        }
    }

    final class Navegacion: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var error: String?
        var recarga: Int

        init(error: Binding<String?>, recarga: Int) {
            _error = error
            self.recarga = recarga
        }

        private func permitida(_ url: URL) -> Bool {
            guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
            if host == "futures.testnet.mexc.com" { return true }
            return (host == "www.mexc.com" || host == "mexc.com") && url.lastPathComponent == "login"
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.targetFrame?.isMainFrame == false {
                decisionHandler(.allow)
                return
            }
            guard let url = navigationAction.request.url, permitida(url) else {
                error = "La vista solo abre MEXC Demo y su inicio de sesión. Si MEXC requiere otro paso, usa Abrir en navegador."
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if !navigationResponse.isForMainFrame {
                decisionHandler(.allow)
                return
            }
            guard let url = navigationResponse.response.url, permitida(url) else {
                error = "MEXC redirigió fuera de la vista demo. Puedes continuar con Abrir en navegador."
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil,
               let url = navigationAction.request.url, permitida(url) {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            error = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError fallo: Error) {
            if (fallo as NSError).code != NSURLErrorCancelled {
                error = "No se pudo cargar MEXC Demo. Puedes reintentar o abrirlo en el navegador."
            }
        }
    }
}
