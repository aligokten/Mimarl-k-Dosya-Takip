import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Ruhsat Hesap paneli — web'deki bağımsız sayfanın (webapp/public/ruhsat-hesap)
/// uygulama paketine gömülü kopyası. Çevrimdışı çalışır, veriyi yalnızca bu
/// cihazdaki WebView deposunda tutar. Lisanslı yazı tipi pakete konmadığı için
/// sayfa sistem yazı tipine düşer.
struct RuhsatHesapView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: "ruhsat-hesap", withExtension: "html") {
                HesapWebView(fileURL: url, dark: colorScheme == .dark)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                ContentUnavailableView("Hesap paneli bulunamadı", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationTitle("Ruhsat Hesap")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// Sayfadaki indirme (blob + <a download>) ve yazdırma çağrılarını yerel
// karşılıklarına yönlendiren köprü. Tema da buradan aktarılır.
private let bridgeScript = """
(function(){
  function post(m){ try { window.webkit.messageHandlers.ruhsat360.postMessage(m); } catch(e) {} }
  window.downloadBlob = function(blob, fileName){
    var r = new FileReader();
    r.onload = function(){ post({ tur: "indir", ad: String(fileName || "dosya"), veri: String(r.result || "") }); };
    r.readAsDataURL(blob);
  };
  window.print = function(){ post({ tur: "yazdir" }); };
})();
"""

private func themeScript(_ dark: Bool) -> String {
    "document.documentElement.dataset.theme = '\(dark ? "dark" : "light")';"
}

#if os(iOS)
private typealias PlatformRepresentable = UIViewRepresentable
#else
private typealias PlatformRepresentable = NSViewRepresentable
#endif

private struct HesapWebView: PlatformRepresentable {
    let fileURL: URL
    let dark: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func makeWebView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: themeScript(dark), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.add(context.coordinator, name: "ruhsat360")
        config.userContentController = controller
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        #if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        context.coordinator.webView = webView
        context.coordinator.lastDark = dark
        webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        return webView
    }

    private func update(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastDark != dark else { return }
        context.coordinator.lastDark = dark
        webView.evaluateJavaScript(themeScript(dark))
    }

    #if os(iOS)
    func makeUIView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateUIView(_ webView: WKWebView, context: Context) { update(webView, context: context) }
    #else
    func makeNSView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateNSView(_ webView: WKWebView, context: Context) { update(webView, context: context) }
    #endif

    static func dismantle(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "ruhsat360")
    }
    #if os(iOS)
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) { dismantle(uiView, coordinator: coordinator) }
    #else
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) { dismantle(nsView, coordinator: coordinator) }
    #endif

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
        weak var webView: WKWebView?
        var lastDark = true

        // Yerel sayfadan dışarı gezinme yok; bağlantılar tarayıcıda açılır.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if url.isFileURL || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" {
                return .allow
            }
            if url.scheme == "https" || url.scheme == "mailto" {
                #if os(iOS)
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                #else
                NSWorkspace.shared.open(url)
                #endif
            }
            return .cancel
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let tur = body["tur"] as? String else { return }
            switch tur {
            case "indir":
                guard let name = body["ad"] as? String, let dataURL = body["veri"] as? String,
                      let comma = dataURL.firstIndex(of: ","),
                      let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
                      data.count < 50_000_000 else { return }
                save(data: data, fileName: Self.safeFileName(name))
            case "yazdir":
                printPage()
            default:
                break
            }
        }

        static func safeFileName(_ name: String) -> String {
            let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "ruhsat-hesap" : String(trimmed.prefix(120))
        }

        private func save(data: Data, fileName: String) {
            #if os(iOS)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            do { try data.write(to: url, options: .atomic) } catch { return }
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            guard let presenter = webView?.window?.rootViewController?.topMost else { return }
            activity.popoverPresentationController?.sourceView = webView
            activity.popoverPresentationController?.sourceRect = CGRect(x: (webView?.bounds.midX ?? 0), y: 40, width: 1, height: 1)
            presenter.present(activity, animated: true)
            #else
            let panel = NSSavePanel()
            panel.nameFieldStringValue = fileName
            panel.canCreateDirectories = true
            let handler: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                try? data.write(to: url, options: .atomic)
            }
            if let window = webView?.window {
                panel.beginSheetModal(for: window, completionHandler: handler)
            } else {
                handler(panel.runModal())
            }
            #endif
        }

        private func printPage() {
            guard let webView else { return }
            #if os(iOS)
            let controller = UIPrintInteractionController.shared
            controller.printFormatter = webView.viewPrintFormatter()
            controller.present(animated: true)
            #else
            let operation = webView.printOperation(with: NSPrintInfo.shared)
            operation.view?.frame = webView.bounds
            if let window = webView.window {
                operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                operation.run()
            }
            #endif
        }

        // alert / confirm — WKWebView bunları kendisi göstermez.
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
            #if os(iOS)
            guard let presenter = webView.window?.rootViewController?.topMost else { return }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in done.resume() })
                presenter.present(alert, animated: true)
            }
            #else
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "Tamam")
            alert.runModal()
            #endif
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
            #if os(iOS)
            guard let presenter = webView.window?.rootViewController?.topMost else { return false }
            return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in done.resume(returning: false) })
                alert.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in done.resume(returning: true) })
                presenter.present(alert, animated: true)
            }
            #else
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "Tamam")
            alert.addButton(withTitle: "Vazgeç")
            return alert.runModal() == .alertFirstButtonReturn
            #endif
        }

        #if os(macOS)
        // <input type="file"> (JSON aç) için macOS dosya seçici.
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = false
            return panel.runModal() == .OK ? panel.urls : nil
        }
        #endif
    }
}

#if os(iOS)
private extension UIViewController {
    var topMost: UIViewController {
        var top = self
        while let next = top.presentedViewController { top = next }
        return top
    }
}
#endif
