import SwiftUI
import UniformTypeIdentifiers
#if canImport(QuickLook)
import QuickLook
#endif
#if os(macOS)
import AppKit
#endif

/// Ofis Evrakı: vergi levhası, ticaret/meslek odası, yetki belgeleri gibi
/// ofise ait evrak (web'deki "Ofis Evrakı" sayfası). Üyeler görür ve açar;
/// yalnızca yönetici ekler, düzenler, siler.
struct OfficeDocumentsView: View {
    @Environment(OfficeStore.self) private var store
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}
    var embedded = false

    @State private var search = ""
    @State private var showScanner = false
    @State private var showImporter = false
    @State private var pending: PendingFile?
    @State private var editing: OfficeDocument?
    @State private var toDelete: OfficeDocument?
    @State private var previewURL: URL?
    @State private var busy = false
    @State private var errorMessage: String?

    struct PendingFile: Identifiable {
        let id = UUID()
        let data: Data
        let fileExtension: String
        let contentType: String
        let suggestedName: String
    }

    private var filtered: [OfficeDocument] {
        let locale = Locale(identifier: "tr_TR")
        let query = search.trimmingCharacters(in: .whitespaces).lowercased(with: locale)
        guard !query.isEmpty else { return store.officeDocuments }
        return store.officeDocuments.filter { doc in
            [doc.name, doc.note ?? "", doc.category.label].joined(separator: " ").lowercased(with: locale).contains(query)
        }
    }

    private var groups: [(OfficeDocument.Category, [OfficeDocument])] {
        OfficeDocument.Category.allCases.compactMap { category in
            let docs = filtered.filter { $0.category == category }
            return docs.isEmpty ? nil : (category, docs)
        }
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
        List {
            ForEach(groups, id: \.0) { category, docs in
                Section(category.label) {
                    ForEach(docs) { doc in
                        row(doc)
                    }
                }
            }
            if busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("İşleniyor…").foregroundStyle(Brand.muted)
                }
                .glassRow()
            }
        }
        .brandBackground()
        .overlay {
            if filtered.isEmpty && !busy {
                if search.isEmpty {
                    ContentUnavailableView(
                        "Ofis evrakı yok",
                        systemImage: "folder.badge.person.crop",
                        description: Text(store.isAdmin
                            ? "Vergi levhası, oda ve yetki belgeleri gibi ofis evrakını + ile ekleyin."
                            : "Ofis yöneticisi vergi levhası, oda ve yetki belgelerini buraya ekler.")
                    )
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle("Ofis Evrakı")
        .searchable(text: $search, prompt: "Evrak adı, tür ya da not")
        .toolbar {
            ToolbarItemGroup {
                if store.isAdmin {
                    Menu {
                        #if os(iOS)
                        if DocumentScanner.isSupported {
                            Button("Belge Tara", systemImage: "doc.viewfinder") { showScanner = true }
                        }
                        #endif
                        Button("Dosya Seç", systemImage: "folder") { showImporter = true }
                    } label: {
                        Label("Evrak Ekle", systemImage: "plus")
                    }
                    .disabled(busy)
                }
                if !embedded {
                    NotificationsButton(action: onShowNotifications)
                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
        }
        #if canImport(QuickLook)
        .quickLookPreview($previewURL)
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner { data in
                showScanner = false
                if let data {
                    pending = PendingFile(data: data, fileExtension: "pdf", contentType: "application/pdf", suggestedName: "Taranan evrak")
                }
            }
            .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $showImporter, allowedContentTypes: DocumentFileTypes.allowed) { result in
            switch result {
            case .success(let url):
                importFile(at: url)
            case .failure(let error):
                errorMessage = "Dosya açılamadı: \(error.localizedDescription)"
            }
        }
        .sheet(item: $pending) { file in
            OfficeDocumentForm(title: "Ofis Evrakı Ekle", name: file.suggestedName, category: .vergi, expiryDate: nil, note: nil, confirm: "Yükle") { name, category, expiry, note in
                run("Evrak yüklenemedi.") {
                    try await store.uploadOfficeDocument(
                        name: name, category: category, expiryDate: expiry, note: note,
                        data: file.data, fileExtension: file.fileExtension, contentType: file.contentType
                    )
                }
            }
        }
        .sheet(item: $editing) { doc in
            OfficeDocumentForm(title: "Evrakı Düzenle", name: doc.name, category: doc.category, expiryDate: doc.expiryDate, note: doc.note, confirm: "Kaydet") { name, category, expiry, note in
                run("Evrak kaydedilemedi.") {
                    try await store.updateOfficeDocument(doc, name: name, category: category, expiryDate: expiry, note: note)
                }
            }
        }
        .confirmationDialog("Evrakı sil", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
            Button("Sil", role: .destructive) {
                if let doc = toDelete {
                    run("Evrak silinemedi.") { try await store.deleteOfficeDocument(doc) }
                }
                toDelete = nil
            }
        } message: {
            Text("\"\(toDelete?.name ?? "")\" ve dosyası silinecek.")
        }
        .alert("İşlem tamamlanamadı", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func row(_ doc: OfficeDocument) -> some View {
        Button { open(doc) } label: {
            HStack(spacing: 12) {
                Image(systemName: DocumentFileTypes.isCAD(extension: (doc.storagePath as NSString).pathExtension) ? "pencil.and.ruler" : "doc.richtext")
                    .foregroundStyle(Brand.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(doc.name).foregroundStyle(Brand.ink)
                    if let note = doc.note {
                        Text(note).font(.caption).foregroundStyle(Brand.muted).lineLimit(1)
                    }
                }
                Spacer()
                if let days = doc.daysLeft {
                    Text(expiryLabel(days, day: doc.expiryDate))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(days < 0 ? Brand.red : days <= 30 ? Brand.amber : Brand.muted)
                }
            }
        }
        .glassRow()
        .contextMenu {
            Button("Aç", systemImage: "arrow.up.forward.square") { open(doc) }
            if store.isAdmin {
                Button("Düzenle", systemImage: "pencil") { editing = doc }
                Button("Sil", systemImage: "trash", role: .destructive) { toDelete = doc }
            }
        }
        .swipeActions {
            if store.isAdmin {
                Button("Sil", systemImage: "trash", role: .destructive) { toDelete = doc }
                Button("Düzenle", systemImage: "pencil") { editing = doc }
            }
        }
    }

    private func expiryLabel(_ days: Int, day: String?) -> String {
        if days < 0 { return "Süresi doldu" }
        if days == 0 { return "Bugün doluyor" }
        return "\(DateText.day(day) ?? "") · \(days) gün"
    }

    private func importFile(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard let kind = DocumentFileTypes.kind(of: url) else {
                errorMessage = "Yalnızca PDF, görsel, DWG/DXF, Word, Excel ve ZIP dosyaları eklenebilir."
                return
            }
            guard data.count < OfficeStore.maxDocumentBytes else {
                errorMessage = "Dosya 25 MB'tan büyük olamaz."
                return
            }
            pending = PendingFile(data: data, fileExtension: kind.fileExtension, contentType: kind.contentType, suggestedName: url.deletingPathExtension().lastPathComponent)
        } catch {
            errorMessage = "Dosya okunamadı: \(error.localizedDescription)"
        }
    }

    /// Dosya yetkili bağlantıyla indirilip Quick Look'ta (Mac'te CAD için
    /// varsayılan programda) açılır.
    private func open(_ doc: OfficeDocument) {
        guard !doc.storagePath.isEmpty else { return }
        Task {
            busy = true
            defer { busy = false }
            do {
                let remote = try await store.downloadURL(storagePath: doc.storagePath)
                let (data, _) = try await URLSession.shared.data(from: remote)
                let ext = (doc.storagePath as NSString).pathExtension
                let safe = doc.name.replacingOccurrences(of: "/", with: "-")
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent(ext.isEmpty ? safe : "\(safe).\(ext)")
                try data.write(to: file)
                #if os(macOS)
                if DocumentFileTypes.isCAD(extension: ext), NSWorkspace.shared.open(file) { return }
                #endif
                previewURL = file
            } catch {
                errorMessage = "Evrak açılamadı: \(error.localizedDescription)"
            }
        }
    }

    private func run(_ fallback: String, _ operation: @escaping () async throws -> Void) {
        Task {
            busy = true
            defer { busy = false }
            do {
                try await operation()
            } catch {
                errorMessage = error.localizedDescription.isEmpty ? fallback : error.localizedDescription
            }
        }
    }
}

/// Ofis evrakı adı, türü, geçerlilik tarihi ve notu.
struct OfficeDocumentForm: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let confirm: String
    let onSave: (String, OfficeDocument.Category, String?, String?) -> Void

    @State private var name: String
    @State private var category: OfficeDocument.Category
    @State private var hasExpiry: Bool
    @State private var expiry: Date
    @State private var note: String

    init(title: String, name: String, category: OfficeDocument.Category, expiryDate: String?, note: String?, confirm: String,
         onSave: @escaping (String, OfficeDocument.Category, String?, String?) -> Void) {
        self.title = title
        self.confirm = confirm
        self.onSave = onSave
        _name = State(initialValue: name)
        _category = State(initialValue: category)
        let parsed = DateText.parse(expiryDate)
        _hasExpiry = State(initialValue: parsed != nil)
        _expiry = State(initialValue: parsed ?? Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date())
        _note = State(initialValue: note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Evrak adı", text: $name)
                        Picker("Tür", selection: $category) {
                            ForEach(OfficeDocument.Category.allCases) { c in
                                Text(c.label).tag(c)
                            }
                        }
                        TextField("Not (belge no, veren kurum…)", text: $note, axis: .vertical)
                            .lineLimit(1...3)
                    }
                    Section {
                        Toggle("Geçerlilik tarihi var", isOn: $hasExpiry)
                        if hasExpiry {
                            DatePicker("Geçerlilik", selection: $expiry, displayedComponents: .date)
                                .environment(\.locale, Locale(identifier: "tr_TR"))
                        }
                    } footer: {
                        Text("Süresi dolmadan önce ofis yöneticilerine hatırlatma gönderilir.")
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirm) {
                        let formatter = DateFormatter()
                        formatter.calendar = Calendar(identifier: .gregorian)
                        formatter.locale = Locale(identifier: "en_US_POSIX")
                        formatter.dateFormat = "yyyy-MM-dd"
                        onSave(name, category, hasExpiry ? formatter.string(from: expiry) : nil, note)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }
}
