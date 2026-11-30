import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Ofis içi sohbet — web: ChatWidget. App Store kuralı 1.2 gereği mesaj
/// şikayet edilebilir, gönderen engellenebilir; şikayetler ofis yöneticisine
/// ve platform yöneticisine düşer.
struct ChatView: View {
    @Environment(SessionStore.self) private var session
    @Environment(OfficeStore.self) private var store
    @Environment(\.openURL) private var openURL
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}

    @AppStorage("chat.rulesAccepted") private var rulesAccepted = false
    @State private var draft = ""
    @State private var sending = false
    @State private var errorMessage: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var importingFile = false
    @State private var reporting: ChatMessage?
    @State private var deleting: ChatMessage?
    @State private var showReports = false
    @State private var showBlocked = false
    @State private var opened: MevzuatView.OpenedDoc?
    @FocusState private var composerFocused: Bool

    private var myUid: String? { store.myUid }
    private var senderName: String {
        let name = session.member?.displayName.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? (session.member?.email ?? "Üye") : name
    }
    private var visible: [ChatMessage] { store.chat.filter { !store.blockedUids.contains($0.fromUid) } }
    private var openReports: Int { store.chatReports.filter(\.isOpen).count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                messages
                composer
            }
            .background(AppBackground())
            .navigationTitle("Ofis Sohbeti")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup {
                    if store.isAdmin {
                        Button {
                            showReports = true
                        } label: {
                            Label(openReports > 0 ? "Şikayetler (\(openReports))" : "Şikayetler",
                                  systemImage: openReports > 0 ? "exclamationmark.bubble.fill" : "exclamationmark.bubble")
                        }
                        .tint(openReports > 0 ? Brand.red : nil)
                    }
                    if !store.blockedUids.isEmpty {
                        Button("Engellenenler", systemImage: "hand.raised") { showBlocked = true }
                    }
                    NotificationsButton(action: onShowNotifications)
                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
            .sheet(item: $reporting) { message in
                ChatReportSheet(message: message)
            }
            .sheet(isPresented: $showReports) { ChatReportsView() }
            .sheet(isPresented: $showBlocked) { BlockedMembersView() }
            #if os(iOS)
            .sheet(item: $opened) { SafariView(url: $0.url).ignoresSafeArea() }
            #endif
            .confirmationDialog("Mesaj silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Sil", role: .destructive) {
                    if let message = deleting { run { try await store.deleteChatMessage(message) } }
                    deleting = nil
                }
            }
            .alert("Sohbet", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { sendFile(at: url) }
            }
            .onChange(of: photoItem) { _, item in
                if let item { sendPhoto(item) }
            }
            .sheet(isPresented: Binding(get: { !rulesAccepted }, set: { _ in })) {
                ChatRulesSheet { rulesAccepted = true }
                    .interactiveDismissDisabled()
            }
        }
    }

    // MARK: Mesajlar

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if store.chatLoaded && visible.isEmpty {
                        ContentUnavailableView("Henüz mesaj yok", systemImage: "bubble.left.and.bubble.right",
                                               description: Text("Ofisteki herkesle buradan yazışın; dosya ve fotoğraf da gönderebilirsiniz."))
                            .padding(.top, 60)
                    }
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, message in
                        let previous = index > 0 ? visible[index - 1] : nil
                        ChatBubble(
                            message: message,
                            isMine: message.fromUid == myUid,
                            showName: previous?.fromUid != message.fromUid,
                            onOpen: open
                        )
                        .id(message.id)
                        .contextMenu { menu(for: message) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: visible.last?.id) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func menu(for message: ChatMessage) -> some View {
        if let text = message.text {
            Button("Kopyala", systemImage: "doc.on.doc") { Clipboard.copy(text) }
        }
        if message.fromUid != myUid {
            Button("Şikayet Et", systemImage: "exclamationmark.bubble") { reporting = message }
            Button("\(message.fromName) kişisini engelle", systemImage: "hand.raised") {
                run { try await store.setBlocked(message.fromUid, blocked: true) }
            }
        }
        if message.fromUid == myUid || store.isAdmin {
            Button("Sil", systemImage: "trash", role: .destructive) { deleting = message }
        }
    }

    // MARK: Yazma alanı

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Fotoğraf", systemImage: "photo")
                }
                Button("Dosya", systemImage: "doc") { importingFile = true }
            } label: {
                Image(systemName: "paperclip")
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            .menuIndicator(.hidden)
            .disabled(sending)
            .accessibilityLabel("Ek gönder")

            TextField("Mesaj yazın", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .focused($composerFocused)
                .onSubmit(send)

            if sending {
                ProgressView().frame(width: 36, height: 36)
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(Brand.orange)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel("Gönder")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !sending else { return }
        draft = ""
        sending = true
        Task {
            do {
                try await store.sendChat(text: text, senderName: senderName)
            } catch {
                draft = text
                errorMessage = error.localizedDescription
            }
            sending = false
        }
    }

    private func sendPhoto(_ item: PhotosPickerItem) {
        sending = true
        Task {
            defer { sending = false; photoItem = nil }
            do {
                guard let raw = try await item.loadTransferable(type: Data.self) else { return }
                // HEIC web tarayıcılarında açılmaz; JPEG'e çevrilir.
                let jpeg = Self.jpegData(raw) ?? raw
                let name = "foto-\(Int(Date().timeIntervalSince1970)).jpg"
                try await store.sendChatFile(data: jpeg, fileName: name, contentType: "image/jpeg", senderName: senderName)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func sendFile(at url: URL) {
        sending = true
        Task {
            defer { sending = false }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                try await store.sendChatFile(data: data, fileName: url.lastPathComponent, contentType: type, senderName: senderName)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    static func jpegData(_ data: Data) -> Data? {
        #if os(iOS)
        guard let image = UIImage(data: data) else { return nil }
        return image.jpegData(compressionQuality: 0.8)
        #else
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        #endif
    }

    private func open(_ url: URL) {
        #if os(iOS)
        opened = MevzuatView.OpenedDoc(url: url)
        #else
        openURL(url)
        #endif
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { errorMessage = error.localizedDescription }
        }
    }
}

// MARK: - Balon

private struct ChatBubble: View {
    let message: ChatMessage
    let isMine: Bool
    let showName: Bool
    let onOpen: (URL) -> Void

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 48) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                if showName && !isMine {
                    Text(message.fromName).font(.caption.weight(.semibold)).foregroundStyle(Brand.orange)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if message.fileKind == .image, let url = message.url {
                        Button { onOpen(url) } label: {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else if phase.error != nil {
                                    Label(message.fileName ?? "Fotoğraf", systemImage: "photo")
                                } else {
                                    ProgressView()
                                }
                            }
                            .frame(maxWidth: 240, maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fotoğraf: \(message.fileName ?? "")")
                    } else if let url = message.url {
                        Button { onOpen(url) } label: {
                            Label(message.fileName ?? "Dosya", systemImage: message.fileKind == .pdf ? "doc.richtext" : "doc")
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                    }
                    if let text = message.text {
                        Text(text).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(isMine ? Color.white : Brand.ink)
                .background(
                    isMine ? AnyShapeStyle(Brand.orange) : AnyShapeStyle(.thinMaterial),
                    in: RoundedRectangle(cornerRadius: 16)
                )
                if let date = message.date {
                    Text(date, format: .dateTime.day().month().hour().minute())
                        .font(.caption2).foregroundStyle(Brand.muted)
                }
            }
            if !isMine { Spacer(minLength: 48) }
        }
    }
}

// MARK: - Kurallar, şikayet, engellenenler, yönetici listesi

private struct ChatRulesSheet: View {
    let onAccept: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Ofis sohbeti yalnızca ofisinizdeki kişilerle yazışmak içindir.")
                        .font(.headline)
                    Label("Hakaret, taciz, ayrımcılık, müstehcen ya da yasa dışı içerik paylaşmak yasaktır.", systemImage: "nosign")
                    Label("Uygunsuz bir mesaja basılı tutup “Şikayet Et” deyin. Şikayet ofis yöneticisine ve Ruhsat360'a iletilir, 24 saat içinde incelenir.", systemImage: "exclamationmark.bubble")
                    Label("Bir kişiyi engellediğinizde mesajlarını görmez, bildirimlerini almazsınız.", systemImage: "hand.raised")
                    Label("Kurallara uymayan mesajlar silinir; kişi ofisten çıkarılabilir.", systemImage: "trash")
                }
                .padding()
            }
            .navigationTitle("Sohbet kuralları")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Kabul ediyorum", action: onAccept) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ChatReportSheet: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let message: ChatMessage
    @State private var reason: ChatReportReason = .inappropriate
    @State private var note = ""
    @State private var blockToo = false
    @State private var sending = false
    @State private var errorMessage: String?
    @State private var done = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Mesaj") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.fromName).font(.caption.weight(.semibold))
                        Text(message.text ?? message.fileName ?? "").lineLimit(4)
                    }
                }
                if done {
                    Section {
                        Label("Şikayetiniz ofis yöneticisine ve Ruhsat360'a iletildi.", systemImage: "checkmark.circle")
                            .foregroundStyle(Brand.emerald)
                    }
                } else {
                    Section("Neden") {
                        Picker("Neden", selection: $reason) {
                            ForEach(ChatReportReason.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        TextField("Açıklama (isteğe bağlı)", text: $note, axis: .vertical).lineLimit(2...4)
                    }
                    Section {
                        Toggle("\(message.fromName) kişisini de engelle", isOn: $blockToo)
                    }
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(Brand.red) }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Şikayet Et")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(done ? "Kapat" : "Vazgeç") { dismiss() } }
                if !done {
                    ToolbarItem(placement: .confirmationAction) {
                        if sending { ProgressView() } else { Button("Gönder", action: send) }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    private func send() {
        sending = true
        errorMessage = nil
        Task {
            do {
                try await store.reportChatMessage(message, reason: reason, note: note)
                if blockToo { try await store.setBlocked(message.fromUid, blocked: true) }
                done = true
            } catch {
                errorMessage = error.localizedDescription
            }
            sending = false
        }
    }
}

private struct BlockedMembersView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(store.blockedUids).sorted(), id: \.self) { uid in
                    HStack {
                        Text(store.members.first { $0.id == uid }?.displayName ?? "Ofisten ayrılmış üye")
                        Spacer()
                        Button("Engeli kaldır") {
                            Task {
                                do { try await store.setBlocked(uid, blocked: false) } catch { errorMessage = error.localizedDescription }
                            }
                        }
                    }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(Brand.red) }
            }
            .overlay {
                if store.blockedUids.isEmpty { ContentUnavailableView("Engellenen kişi yok", systemImage: "hand.raised") }
            }
            .navigationTitle("Engellenenler")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tamam") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }
}

/// Yönetici: ofisin sohbet şikayetleri.
private struct ChatReportsView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showResolved = false
    @State private var busy: String?
    @State private var errorMessage: String?

    private var list: [ChatReport] { showResolved ? store.chatReports : store.chatReports.filter(\.isOpen) }

    var body: some View {
        NavigationStack {
            List {
                Toggle("Sonuçlananları göster", isOn: $showResolved)
                ForEach(list) { report in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(report.reason.label) · \(report.reporterName) → \(report.reportedName)")
                            .font(.caption).foregroundStyle(Brand.muted)
                        Text(report.messageText ?? report.messageFileName.map { "Dosya: \($0)" } ?? "(boş)")
                        if let note = report.note { Text("Not: \(note)").font(.caption).foregroundStyle(Brand.muted) }
                        if report.isOpen {
                            HStack {
                                Button("Mesajı sil", role: .destructive) { resolve(report, delete: true) }
                                    .buttonStyle(.borderedProminent).tint(Brand.red)
                                Button("Yoksay") { resolve(report, delete: false) }
                                    .buttonStyle(.bordered)
                                if busy == report.id { ProgressView() }
                            }
                            .disabled(busy != nil)
                        } else {
                            Text("Sonuçlandı").font(.caption).foregroundStyle(Brand.emerald)
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(Brand.red) }
            }
            .overlay {
                if list.isEmpty { ContentUnavailableView("Açık şikayet yok", systemImage: "checkmark.bubble") }
            }
            .navigationTitle("Sohbet şikayetleri")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tamam") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #endif
    }

    private func resolve(_ report: ChatReport, delete: Bool) {
        busy = report.id
        Task {
            do { try await store.resolveChatReport(report, deleteMessage: delete) } catch { errorMessage = error.localizedDescription }
            busy = nil
        }
    }
}
