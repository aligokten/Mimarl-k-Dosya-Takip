import SwiftUI
import WebKit
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Şablonu proje, vekil ve uzman bilgileriyle doldurur; A4 PDF olarak
/// paylaşır, kaydeder ya da yazdırır. Alan adları ve doldurma kuralları
/// web ile aynıdır (TemplateTokens.swift, template-fill.js).
struct TemplateFillView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    let template: DocTemplate
    var professional: Professional?

    @State private var projectId = ""
    @State private var vekilUid = ""
    @State private var professionalId = ""
    @State private var dateOn = false
    @State private var manual: [String: String] = [:]
    @State private var ekler: [String] = []
    @State private var eklerTouched = false
    @State private var yeniEk = ""
    @State private var docTokens: [String] = []
    @State private var missing: [String] = []
    @State private var loaded = false
    @State private var busy = false
    @State private var showOptions = false
    @State private var errorMessage: String?
    @State private var exportFile: ExportFile?
    @State private var doc = DocController()

    init(template: DocTemplate, professional: Professional? = nil) {
        self.template = template
        self.professional = professional
        _professionalId = State(initialValue: professional?.id ?? "")
        _dateOn = State(initialValue: template.isTaahhutname || professional != nil)
    }

    private var isWide: Bool { sizeClass != .compact }
    private var project: Project? { store.project(id: projectId) }
    private var vekil: OfficeMember? { store.members.first { $0.id == vekilUid } }
    private var selectedProfessional: Professional? { store.professionals.first { $0.id == professionalId } ?? professional }

    /// Otomatik alanlar (elle girilenler hariç).
    private var autoTokens: TemplateTokens.Tokens {
        var t: TemplateTokens.Tokens = [:]
        let date = dateOn ? TemplateTokens.today() : nil
        if let pro = selectedProfessional, let project {
            t = TemplateTokens.taahhutname(project: project, contacts: store.contacts, pro: pro, date: date)
        } else {
            if let project { t.merge(TemplateTokens.project(project, contacts: store.contacts)) { _, n in n } }
            if let pro = selectedProfessional { t.merge(TemplateTokens.professional(pro)) { _, n in n } }
        }
        if let vekil { t.merge(TemplateTokens.vekil(vekil)) { _, n in n } }
        if let date { t["TARİH"] = date }
        return t
    }

    private var allTokens: TemplateTokens.Tokens {
        var t = autoTokens
        for (key, value) in manual {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { t[key] = v }
        }
        return t
    }

    /// Belgede olup otomatik dolmayan alanlar: elle doldurulabilir.
    private var manualKeys: [String] {
        let auto = autoTokens
        return docTokens.filter { auto[$0] == nil }
    }

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: 0) {
                    optionsForm.frame(width: 360)
                    Divider()
                    preview
                }
            } else {
                preview
                    .sheet(isPresented: $showOptions) {
                        NavigationStack {
                            optionsForm
                                .navigationTitle("Bilgiler")
                                #if os(iOS)
                                .navigationBarTitleDisplayMode(.inline)
                                #endif
                                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tamam") { showOptions = false } } }
                        }
                        .presentationDetents([.medium, .large])
                    }
            }
        }
        .background(AppBackground())
        .navigationTitle(template.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup {
                if !isWide {
                    Button("Bilgiler", systemImage: "slider.horizontal.3") { showOptions = true }
                }
                Menu {
                    Button("PDF olarak paylaş", systemImage: "square.and.arrow.up") { exportPDF() }
                    Button("Yazdır", systemImage: "printer") { doc.printDocument() }
                } label: {
                    if busy { ProgressView() } else { Label("PDF", systemImage: "doc.richtext") }
                }
                .disabled(!loaded || busy)
            }
        }
        .task(id: template.id) { await load() }
        .onChange(of: allTokens) { _, _ in Task { await apply() } }
        .onChange(of: ekler) { _, _ in Task { await apply() } }
        .alert("Belge hazırlanamadı", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        #if os(iOS)
        .sheet(item: $exportFile) { file in
            ActivityView(items: [file.url]).ignoresSafeArea()
        }
        #endif
    }

    private var preview: some View {
        DocWebView(controller: doc)
            .overlay {
                if !loaded { ProgressView() }
            }
    }

    private var optionsForm: some View {
        Form {
            Group {
                Section {
                    Picker("Proje", selection: $projectId) {
                        Text("Seçilmedi").tag("")
                        ForEach(store.projects) { Text($0.name).tag($0.id) }
                    }
                    Picker("Uzman (müellif)", selection: $professionalId) {
                        Text("Seçilmedi").tag("")
                        ForEach(store.professionals) { Text($0.name).tag($0.id) }
                    }
                    Picker("Vekil / imzalayan", selection: $vekilUid) {
                        Text("Seçilmedi").tag("")
                        ForEach(store.members) { Text($0.displayName).tag($0.id) }
                    }
                    Toggle("Bugünün tarihi", isOn: $dateOn)
                } header: {
                    Text("Doldurulacak bilgiler")
                } footer: {
                    Text("Vekaletle imzada başvuran bilgileri projeden gelir; yalnızca imza satırı vekile döner.")
                }

                if !manualKeys.isEmpty {
                    Section {
                        ForEach(manualKeys, id: \.self) { key in
                            TextField(key, text: Binding(
                                get: { manual[key] ?? "" },
                                set: { manual[key] = $0 }
                            ))
                        }
                    } header: {
                        Text("Elle doldurulacak alanlar")
                    } footer: {
                        if !missing.isEmpty {
                            Text("Boş kalan \(missing.count) alan belgede kırmızı işaretli; çıktıda köşeli parantezle görünür.")
                        }
                    }
                }

                Section("Ekler") {
                    ForEach(ekler, id: \.self) { ek in
                        Text(ek)
                    }
                    .onDelete { offsets in
                        ekler.remove(atOffsets: offsets)
                        eklerTouched = true
                    }
                    .onMove { from, to in
                        ekler.move(fromOffsets: from, toOffset: to)
                        eklerTouched = true
                    }
                    HStack {
                        TextField("Ek ekle", text: $yeniEk)
                            .onSubmit(addEk)
                        Button("Ekle", action: addEk)
                            .disabled(yeniEk.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Menu("Sık kullanılanlar") {
                        ForEach(Self.ekOnerileri.filter { !ekler.contains($0) }, id: \.self) { ek in
                            Button(ek) { ekler.append(ek); eklerTouched = true }
                        }
                    }
                }
            }
            .glassRow()
        }
        .formStyle(.grouped)
        .brandBackground()
    }

    private func addEk() {
        let value = yeniEk.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !ekler.contains(value) else { return }
        ekler.append(value)
        eklerTouched = true
        yeniEk = ""
    }

    // web: dilekce.ts EK_ONERILERI
    static let ekOnerileri = [
        "Tapu fotokopisi", "İmar durum belgesi (çap)", "Aplikasyon krokisi", "Kot krokisi",
        "Vekaletname", "Kimlik fotokopisi", "Mimari proje", "Statik proje", "Elektrik projesi",
        "Mekanik tesisat projesi", "Zemin etüt raporu", "Numarataj belgesi",
    ]

    private func load() async {
        do {
            let result = try await doc.load(body: template.body)
            docTokens = result.tokens
            ekler = result.ekler
            eklerTouched = false
            loaded = true
            await apply()
        } catch {
            errorMessage = "Şablon açılamadı: \(error.localizedDescription)"
        }
    }

    private func apply() async {
        guard loaded else { return }
        missing = (try? await doc.apply(tokens: allTokens, ekler: eklerTouched ? ekler : nil)) ?? missing
    }

    private var fileName: String {
        let parts = [template.title, selectedProfessional?.name, project?.name].compactMap { $0 }
        let raw = parts.joined(separator: " - ")
        let cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return String(cleaned.prefix(120)) + ".pdf"
    }

    private func exportPDF() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await doc.makePDF()
                #if os(iOS)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                try data.write(to: url, options: .atomic)
                exportFile = ExportFile(url: url)
                #else
                let panel = NSSavePanel()
                panel.nameFieldStringValue = fileName
                panel.allowedContentTypes = [.pdf]
                if panel.runModal() == .OK, let url = panel.url {
                    try data.write(to: url, options: .atomic)
                }
                #endif
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ExportFile: Identifiable { let id = UUID(); let url: URL }

#if os(iOS)
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

// MARK: - Belge görünümü

/// Şablon sayfasını tutan WebView denetleyicisi. Sayfanın kendi betikleri
/// kapalıdır (şablon gövdesi kullanıcı verisidir); doldurma betiği
/// uygulamanın ayrı içerik dünyasında çalışır.
@MainActor
final class DocController: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private static let world = WKContentWorld.world(name: "ruhsat360-sablon")

    struct LoadResult { let tokens: [String]; let ekler: [String] }

    struct DocError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        if let url = Bundle.main.url(forResource: "template-fill", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world)
            )
        }
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1000), configuration: config)
        super.init()
        webView.navigationDelegate = self
        #if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
    }

    func load(body: String) async throws -> LoadResult {
        guard let url = Bundle.main.url(forResource: "template-shell", withExtension: "html"),
              let shell = try? String(contentsOf: url, encoding: .utf8) else {
            throw DocError(message: "Şablon görünümü pakette bulunamadı.")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadContinuation = continuation
            webView.loadHTMLString(shell, baseURL: nil)
        }
        let value = try await webView.callAsyncJavaScript(
            "return R360.load(html);", arguments: ["html": body], in: nil, contentWorld: Self.world
        )
        let dict = value as? [String: Any] ?? [:]
        return LoadResult(tokens: dict["tokens"] as? [String] ?? [], ekler: dict["ekler"] as? [String] ?? [])
    }

    func apply(tokens: [String: String], ekler: [String]?) async throws -> [String] {
        var args: [String: Any] = ["tokens": tokens]
        args["ekler"] = ekler ?? NSNull()
        let value = try await webView.callAsyncJavaScript(
            "return R360.apply(tokens, ekler);", arguments: args, in: nil, contentWorld: Self.world
        )
        return value as? [String] ?? []
    }

    private func setOutput(_ on: Bool) async {
        _ = try? await webView.callAsyncJavaScript(
            "return R360.output(on);", arguments: ["on": on], in: nil, contentWorld: Self.world
        )
    }

    /// A4, 2 cm kenar boşluklu, sayfalara bölünmüş PDF.
    func makePDF() async throws -> Data {
        await setOutput(true)
        defer { Task { await setOutput(false) } }
        let paper = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let margin: CGFloat = 56.7
        #if os(iOS)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper.insetBy(dx: margin, dy: margin)), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        guard data.length > 0 else { throw DocError(message: "PDF oluşturulamadı.") }
        return data as Data
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        let info = NSPrintInfo()
        info.paperSize = paper.size
        info.topMargin = margin; info.bottomMargin = margin
        info.leftMargin = margin; info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.view?.frame = webView.bounds
        guard let window = webView.window else { throw DocError(message: "Belge penceresi bulunamadı.") }
        let ok = await PrintRunner.run(operation, in: window)
        defer { try? FileManager.default.removeItem(at: url) }
        guard ok, let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw DocError(message: "PDF oluşturulamadı.")
        }
        return data
        #endif
    }

    func printDocument() {
        #if os(iOS)
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        controller.printInfo = info
        controller.printFormatter = webView.viewPrintFormatter()
        controller.present(animated: true)
        #else
        let info = NSPrintInfo.shared
        info.horizontalPagination = .fit
        let operation = webView.printOperation(with: info)
        operation.view?.frame = webView.bounds
        if let window = webView.window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        }
        #endif
    }

    // Yalnızca ilk yükleme; şablondaki bağlantılar sayfa içinde açılmaz.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url?.absoluteString ?? "about:blank"
        return url == "about:blank" && action.targetFrame?.isMainFrame != false ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }
}

#if os(macOS)
/// NSPrintOperation'ı pencere üzerinde panelsiz çalıştırıp bitişini bekler
/// (WKWebView yazdırması yalnızca runModal ile içerik üretir).
@MainActor
private final class PrintRunner: NSObject {
    private var continuation: CheckedContinuation<Bool, Never>?

    static func run(_ operation: NSPrintOperation, in window: NSWindow) async -> Bool {
        let runner = PrintRunner()
        return await withCheckedContinuation { continuation in
            runner.continuation = continuation
            operation.runModal(
                for: window, delegate: runner,
                didRun: #selector(PrintRunner.printOperationDidRun(_:success:contextInfo:)),
                contextInfo: Unmanaged.passRetained(runner).toOpaque()
            )
        }
    }

    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if let contextInfo { Unmanaged<PrintRunner>.fromOpaque(contextInfo).release() }
        continuation?.resume(returning: success)
        continuation = nil
    }
}
#endif

private struct DocWebView {
    let controller: DocController
}

#if os(iOS)
extension DocWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { controller.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
extension DocWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
