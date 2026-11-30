import SwiftUI
import CoreImage.CIFilterBuiltins
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Müşteri takip bağlantısı (web: ShareCard). Müşteri girişsiz, salt okunur
/// bir sayfada yalnızca hizmet aşamalarını ve ilerlemeyi görür; TC, telefon,
/// adres, evrak ve notlar paylaşılmaz.
struct ShareSection: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.openURL) private var openURL
    let project: Project

    @State private var busy = false
    @State private var errorMessage: String?
    @State private var confirmDisable = false
    @State private var showQR = false
    @State private var copied = false

    private var shareURL: URL? {
        guard project.shareEnabled, let token = project.shareToken else { return nil }
        return OfficeStore.publicShareURL(token: token)
    }

    private var client: Contact? { store.contact(id: project.clientId) }
    private var officeName: String { session.office?.name ?? "Ruhsat360 Ofisi" }
    private var clientName: String { client?.name ?? "Müşterimiz" }

    private var linkMessage: String {
        "Sayın \(clientName),\n\(project.name) projenizin güncel durumunu aşağıdaki bağlantıdan takip edebilirsiniz:\n\(shareURL?.absoluteString ?? "")\n\n\(officeName)"
    }

    private var statusMessage: String {
        var text = "Sayın \(clientName),\n\(project.name) projenizin durumu güncellenmiştir: \(project.status.label)."
        if let shareURL { text += "\nGüncel takip: \(shareURL.absoluteString)" }
        return text + "\n\n\(officeName)"
    }

    var body: some View {
        Section {
            if let shareURL {
                Text(shareURL.absoluteString)
                    .font(.brand(.footnote).monospaced())
                    .foregroundStyle(Brand.muted)
                    .textSelection(.enabled)
                    .lineLimit(2)
                HStack {
                    Button(copied ? "Kopyalandı" : "Kopyala", systemImage: copied ? "checkmark" : "doc.on.doc") { copy(shareURL) }
                    Spacer()
                    ShareLink(item: shareURL, message: Text(linkMessage)) {
                        Label("Paylaş", systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(.borderless)
                if let wa = Self.whatsAppURL(phone: client?.phone, text: linkMessage) {
                    Button("WhatsApp ile Gönder", systemImage: "message") { openURL(wa) }
                }
                Button("QR Kodu Göster", systemImage: "qrcode") { showQR = true }
                Link(destination: shareURL) { Label("Önizle", systemImage: "safari") }
                Button("Bağlantıyı Kapat", systemImage: "link.badge.plus", role: .destructive) { confirmDisable = true }
                    .disabled(busy)
            } else {
                Text("Müşterinize girişsiz, salt okunur bir takip bağlantısı verin; projenin hangi aşamada olduğunu kendisi görsün. TC, telefon, adres, evrak ve notlar paylaşılmaz.")
                    .font(.brand(.footnote))
                    .foregroundStyle(Brand.muted)
                Button {
                    toggle(true)
                } label: {
                    if busy { ProgressView() } else { Label("Takip Bağlantısı Oluştur", systemImage: "link") }
                }
                .disabled(busy)
            }
            if let wa = Self.whatsAppURL(phone: client?.phone, text: statusMessage) {
                Button("Durum Bilgisini WhatsApp ile Gönder", systemImage: "paperplane") { openURL(wa) }
            }
            if let errorMessage {
                Text(errorMessage).font(.brand(.caption)).foregroundStyle(Brand.red)
            }
        } header: {
            Text("Müşteri Takip Bağlantısı")
        } footer: {
            if client?.phone == nil {
                Text("WhatsApp ile göndermek için müşterinin telefon numarasını ekleyin.")
            }
        }
        .glassRow()
        .confirmationDialog("Takip bağlantısı kapatılsın mı?", isPresented: $confirmDisable, titleVisibility: .visible) {
            Button("Bağlantıyı Kapat", role: .destructive) { toggle(false) }
        } message: {
            Text("Müşterideki bağlantı artık çalışmayacak. Yeniden açarsanız aynı bağlantı kullanılır.")
        }
        .sheet(isPresented: $showQR) {
            if let shareURL { QRSheet(url: shareURL, title: project.name) }
        }
    }

    private func toggle(_ enabled: Bool) {
        busy = true
        errorMessage = nil
        Task {
            do {
                try await store.setShare(projectId: project.id, enabled: enabled)
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }

    private func copy(_ url: URL) {
        #if canImport(UIKit)
        UIPasteboard.general.url = url
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        #endif
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// wa.me bağlantısı (web: whatsapp.ts normalizeTrPhone ile aynı kural).
    static func whatsAppURL(phone: String?, text: String) -> URL? {
        guard let phone else { return nil }
        var digits = phone.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        if digits.hasPrefix("90") && digits.count == 12 {
            // olduğu gibi
        } else if digits.hasPrefix("0") {
            digits = "90" + digits.dropFirst()
        } else if digits.count == 10 {
            digits = "90" + digits
        }
        var components = URLComponents(string: "https://wa.me/\(digits)")
        components?.queryItems = [URLQueryItem(name: "text", value: text)]
        return components?.url
    }
}

/// Takip bağlantısının QR kodu (yazdırma ya da ekrandan okutma için).
private struct QRSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let title: String

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image = Self.qrImage(url.absoluteString) {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 280, maxHeight: 280)
                        .padding(16)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                        .accessibilityLabel("Takip bağlantısı QR kodu")
                }
                Text(title).font(.brand(.headline, weight: .bold)).foregroundStyle(Brand.ink)
                Text("Müşteriniz telefon kamerasıyla okutarak takip sayfasını açabilir.")
                    .font(.brand(.footnote)).foregroundStyle(Brand.muted).multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackground())
            .navigationTitle("QR Kod")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Kapat") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 460)
        #endif
    }

    static func qrImage(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
