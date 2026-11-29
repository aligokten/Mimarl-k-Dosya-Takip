import SwiftUI
import UniformTypeIdentifiers

struct ProjectDetailView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.openURL) private var openURL
    let project: Project
    @State private var feed = ActivityFeed()
    /// İşlemi süren aşamalar (çift dokunmayı engellemek için).
    @State private var pendingStages: Set<String> = []
    @State private var newNote = ""
    @State private var savingNote = false
    @State private var errorMessage: String?

    // Evrak ekleme
    @State private var showScanner = false
    @State private var showImporter = false
    @State private var pendingUpload: PendingUpload?
    @State private var uploadName = ""
    @State private var uploading = false

    /// Adı sorulmayı bekleyen dosya.
    struct PendingUpload {
        let data: Data
        let fileExtension: String
        let contentType: String
        let suggestedName: String
    }

    var body: some View {
        List {
            summarySection
            locationSection
            peopleSection
            servicesSection
            documentsSection
            notesSection
            activitySection
        }
        .navigationTitle(project.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: project.id) {
            if let officeId = store.officeId {
                feed.start(officeId: officeId, projectId: project.id)
            }
        }
        .onDisappear { feed.stop() }
        #if os(iOS)
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner { data in
                showScanner = false
                if let data {
                    prepareUpload(PendingUpload(
                        data: data,
                        fileExtension: "pdf",
                        contentType: "application/pdf",
                        suggestedName: "Taranan evrak \(DateText.day(ISO8601DateFormatter.webStyle.string(from: Date())) ?? "")"
                    ))
                }
            }
            .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .image]) { result in
            switch result {
            case .success(let url):
                importFile(at: url)
            case .failure(let error):
                errorMessage = "Dosya açılamadı: \(error.localizedDescription)"
            }
        }
        .alert("Evrak adı", isPresented: Binding(
            get: { pendingUpload != nil },
            set: { if !$0 { pendingUpload = nil } }
        )) {
            TextField("Evrak adı", text: $uploadName)
            Button("Vazgeç", role: .cancel) { pendingUpload = nil }
            Button("Yükle") { startUpload() }
        } message: {
            Text("Evrak projeye bu adla eklenecek.")
        }
        .alert(
            "İşlem tamamlanamadı",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - İşlemler

    private func toggle(_ stage: StageTemplate, in service: ProjectService) {
        let key = "\(service.id)/\(stage.id)"
        guard !pendingStages.contains(key) else { return }
        let done = !service.completedStageIds.contains(stage.id)
        pendingStages.insert(key)
        Task {
            do {
                try await store.setStage(projectId: project.id, serviceId: service.id, stageId: stage.id, done: done)
            } catch {
                errorMessage = error.localizedDescription
            }
            pendingStages.remove(key)
        }
    }

    // MARK: - Evrak

    private func importFile(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let type = UTType(filenameExtension: url.pathExtension) ?? .data
            let isPDF = type.conforms(to: .pdf)
            guard isPDF || type.conforms(to: .image) else {
                errorMessage = "Yalnızca PDF ve görsel dosyalar eklenebilir."
                return
            }
            prepareUpload(PendingUpload(
                data: data,
                fileExtension: url.pathExtension.isEmpty ? (isPDF ? "pdf" : "jpg") : url.pathExtension,
                contentType: type.preferredMIMEType ?? (isPDF ? "application/pdf" : "image/jpeg"),
                suggestedName: url.deletingPathExtension().lastPathComponent
            ))
        } catch {
            errorMessage = "Dosya okunamadı: \(error.localizedDescription)"
        }
    }

    private func open(storagePath: String) {
        Task {
            do {
                openURL(try await store.downloadURL(storagePath: storagePath))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func prepareUpload(_ upload: PendingUpload) {
        guard upload.data.count < OfficeStore.maxDocumentBytes else {
            errorMessage = "Dosya 25 MB'tan büyük olamaz."
            return
        }
        uploadName = upload.suggestedName
        pendingUpload = upload
    }

    private func startUpload() {
        guard let upload = pendingUpload else { return }
        let name = uploadName.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingUpload = nil
        guard !name.isEmpty else {
            errorMessage = "Evrak adı boş olamaz."
            return
        }
        uploading = true
        Task {
            do {
                try await store.uploadDocument(
                    projectId: project.id,
                    name: name,
                    data: upload.data,
                    fileExtension: upload.fileExtension,
                    contentType: upload.contentType
                )
            } catch {
                errorMessage = error.localizedDescription
            }
            uploading = false
        }
    }

    private func saveNote() {
        let text = newNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !savingNote else { return }
        savingNote = true
        Task {
            do {
                try await store.addNote(projectId: project.id, text: text)
                newNote = ""
            } catch {
                errorMessage = error.localizedDescription
            }
            savingNote = false
        }
    }

    // MARK: - Bölümler

    private var summarySection: some View {
        Section {
            HStack {
                StatusBadge(status: project.status)
                if let priority = project.priority {
                    Label("\(priority.label) öncelik", systemImage: "flag.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(priority.color)
                }
                Spacer()
            }
            let percent = store.percent(of: project)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("İlerleme")
                    Spacer()
                    Text("%\(percent)").monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressView(value: Double(percent), total: 100)
                    .tint(project.status.color)
            }
            if let updated = DateText.dayTime(project.updatedAt) {
                LabeledContent("Son güncelleme", value: updated)
            }
        }
    }

    @ViewBuilder
    private var locationSection: some View {
        let filled = [
            InfoRow("İl", project.province),
            InfoRow("İlçe", project.district),
            InfoRow("Mahalle", project.neighborhood),
            InfoRow("Ada", project.ada),
            InfoRow("Parsel", project.parsel),
            InfoRow("Pafta", project.pafta),
            InfoRow("Adres", project.address),
        ].compactMap { $0 }
        if !filled.isEmpty {
            Section("Konum") {
                ForEach(filled) { row in
                    LabeledContent(row.label, value: row.value)
                }
            }
        }
    }

    @ViewBuilder
    private var peopleSection: some View {
        let people = [
            PersonRow("Müşteri / İş Sahibi", store.contact(id: project.clientId)),
            PersonRow("Arsa Sahibi", store.contact(id: project.landOwnerId)),
            PersonRow("Müteahhit", store.contact(id: project.contractorId)),
        ].compactMap { $0 }

        if !people.isEmpty {
            Section("Kişiler") {
                ForEach(people) { person in
                    let role = person.role
                    let contact = person.contact
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(contact.name)
                            Text(role).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let url = contact.phoneURL {
                            Link(destination: url) {
                                Image(systemName: "phone.fill")
                            }
                            .accessibilityLabel("\(contact.name) ara")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var servicesSection: some View {
        if !project.services.isEmpty {
            ForEach(project.services) { service in
                let type = store.serviceTypes[service.serviceTypeId]
                Section {
                    HStack {
                        StatusBadge(status: service.status)
                        Spacer()
                        if let target = DateText.day(service.targetDate) {
                            Label(target, systemImage: "calendar")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(type?.stages ?? []) { stage in
                        let done = service.completedStageIds.contains(stage.id)
                        let pending = pendingStages.contains("\(service.id)/\(stage.id)")
                        Button {
                            toggle(stage, in: service)
                        } label: {
                            Label {
                                Text(stage.name)
                                    .foregroundStyle(done ? .secondary : .primary)
                                    .strikethrough(done)
                            } icon: {
                                if pending {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(done ? Color.green : Color.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(pending)
                        .accessibilityHint(done ? "Aşamayı geri al" : "Aşamayı tamamlandı işaretle")
                    }
                } header: {
                    Text(type?.name ?? "Hizmet")
                }
            }
        }
    }

    private var documentsSection: some View {
        Section {
            ForEach(project.documents) { document in
                HStack {
                    Image(systemName: document.isPDF ? "doc.richtext" : document.isImage ? "photo" : "doc")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(document.name)
                        HStack(spacing: 6) {
                            Text(document.kindLabel)
                            if let place = document.physicalLocation {
                                Text("· \(place)")
                            }
                            if let expiry = DateText.day(document.expiryDate) {
                                Text("· \(expiry) tarihine kadar")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let url = document.url {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.forward.square")
                        }
                        .accessibilityLabel("\(document.name) aç")
                    } else if let path = document.storagePath {
                        Button {
                            open(storagePath: path)
                        } label: {
                            Image(systemName: "arrow.up.forward.square")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(document.name) aç")
                    }
                }
            }
            if uploading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Yükleniyor…").foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack {
                Text("Evraklar")
                Spacer()
                Menu {
                    #if os(iOS)
                    if DocumentScanner.isSupported {
                        Button("Belge Tara", systemImage: "doc.viewfinder") { showScanner = true }
                    }
                    #endif
                    Button("Dosya Seç", systemImage: "folder") { showImporter = true }
                } label: {
                    Label("Evrak Ekle", systemImage: "plus.circle")
                        .labelStyle(.iconOnly)
                        .font(.body)
                }
                .disabled(uploading)
                .accessibilityLabel("Evrak ekle")
            }
        }
    }

    private var notesSection: some View {
        Section("Notlar") {
            HStack(alignment: .bottom) {
                TextField("Yeni not…", text: $newNote, axis: .vertical)
                    .lineLimit(1...4)
                Button {
                    saveNote()
                } label: {
                    if savingNote {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Brand.orange)
                .disabled(savingNote || newNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Notu ekle")
            }
            if let notes = project.notes {
                Text(notes)
            }
            ForEach(project.noteList) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.text)
                    Text([note.authorName, DateText.dayTime(note.createdAt) ?? ""]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var activitySection: some View {
        if !feed.items.isEmpty {
            Section("Son hareketler") {
                ForEach(feed.items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.text)
                        Text([item.byName, DateText.dayTime(item.at) ?? ""]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Etiket–değer satırı; değer boşsa satır oluşmaz.
private struct InfoRow: Identifiable {
    let label: String
    let value: String
    var id: String { label }

    init?(_ label: String, _ value: String?) {
        guard let value else { return nil }
        self.label = label
        self.value = value
    }
}

/// Projedeki rolüyle birlikte kişi; kişi atanmamışsa satır oluşmaz.
private struct PersonRow: Identifiable {
    let role: String
    let contact: Contact
    var id: String { role }

    init?(_ role: String, _ contact: Contact?) {
        guard let contact else { return nil }
        self.role = role
        self.contact = contact
    }
}
