import SwiftUI
import UniformTypeIdentifiers
#if canImport(QuickLook)
import QuickLook
#endif
#if os(macOS)
import AppKit
#endif

struct ProjectDetailView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismissView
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

    // Faz 1: düzenleme
    @State private var busy = false
    @State private var showEdit = false
    @State private var showTeam = false
    @State private var showAuthors = false
    @State private var confirmDelete = false
    @State private var editingService: ProjectService?
    @State private var editingDocument: ProjectDocument?
    @State private var documentToDelete: ProjectDocument?
    @State private var editingNote: ProjectNote?
    @State private var noteDraft = ""
    @State private var previewURL: URL?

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
            teamSection
            ShareSection(project: project)
            servicesSection
            addServiceSection
            documentsSection
            notesSection
            activitySection
        }
        .brandBackground()
        .disabled(busy)
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .toolbar { ToolbarItem(placement: .primaryAction) { actionsMenu } }
        .sheet(isPresented: $showEdit) { ProjectFormView(project: project) }
        .sheet(isPresented: $showTeam) {
            SelectionSheet(
                title: "Ekip",
                items: store.members.map { SelectionItem(id: $0.id, title: $0.displayName, subtitle: $0.email) },
                selected: Set(project.memberIds)
            ) { ids in
                run("Ekip kaydedilemedi.") { _ = try await store.projectAction("setMembers", projectId: project.id, ["memberIds": Array(ids)], fallback: "Ekip kaydedilemedi.") }
            }
        }
        .sheet(isPresented: $showAuthors) {
            SelectionSheet(
                title: "Müellifler",
                items: store.professionals.map { SelectionItem(id: $0.id, title: $0.name, subtitle: $0.profession) },
                selected: Set(project.authorIds),
                emptyText: "Henüz uzman eklenmemiş. Uzmanlar web panelinden eklenir."
            ) { ids in
                run("Müellifler kaydedilemedi.") { _ = try await store.projectAction("setAuthors", projectId: project.id, ["authorIds": Array(ids)], fallback: "Müellifler kaydedilemedi.") }
            }
        }
        .sheet(item: $editingService) { service in
            ServiceDateSheet(title: store.serviceTypes[service.serviceTypeId]?.name ?? "Hizmet", date: DateText.parse(service.targetDate)) { date in
                run("Hedef tarih kaydedilemedi.") {
                    _ = try await store.projectAction("updateService", projectId: project.id, ["serviceId": service.id, "targetDate": date.map(Self.dayString) ?? ""], fallback: "Hedef tarih kaydedilemedi.")
                }
            }
        }
        .sheet(item: $editingDocument) { document in
            DocumentEditSheet(document: document, services: serviceOptions) { fields in
                var payload = fields
                payload["documentId"] = document.id
                run("Evrak kaydedilemedi.") { _ = try await store.projectAction("updateDocument", projectId: project.id, payload, fallback: "Evrak kaydedilemedi.") }
            }
        }
        .confirmationDialog("Projeyi sil", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Projeyi Sil", role: .destructive) {
                run("Proje silinemedi.") {
                    try await store.projectAction("delete", projectId: project.id, fallback: "Proje silinemedi.")
                    dismissView()
                }
            }
        } message: {
            Text("\"\(project.name)\" tüm hizmet, evrak ve notlarıyla kalıcı olarak silinecek.")
        }
        .confirmationDialog(
            "Evrakı sil",
            isPresented: Binding(get: { documentToDelete != nil }, set: { if !$0 { documentToDelete = nil } }),
            titleVisibility: .visible,
            presenting: documentToDelete
        ) { document in
            Button("Sil", role: .destructive) {
                run("Evrak silinemedi.") { _ = try await store.projectAction("deleteDocument", projectId: project.id, ["documentId": document.id], fallback: "Evrak silinemedi.") }
            }
        } message: { document in
            Text("\"\(document.name)\" evrakı ve dosyası silinecek.")
        }
        .alert("Notu düzenle", isPresented: Binding(get: { editingNote != nil }, set: { if !$0 { editingNote = nil } })) {
            TextField("Not", text: $noteDraft, axis: .vertical)
            Button("Vazgeç", role: .cancel) { editingNote = nil }
            Button("Kaydet") {
                if let note = editingNote {
                    let text = noteDraft
                    run("Not kaydedilemedi.") { _ = try await store.projectAction("updateNote", projectId: project.id, ["noteId": note.id, "text": text], fallback: "Not kaydedilemedi.") }
                }
                editingNote = nil
            }
        }
        #if canImport(QuickLook)
        .quickLookPreview($previewURL)
        #endif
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
        .fileImporter(isPresented: $showImporter, allowedContentTypes: DocumentFileTypes.allowed) { result in
            switch result {
            case .success(let url):
                importFile(at: url)
            case .failure(let error):
                errorMessage = "Dosya açılamadı: \(error.localizedDescription)"
            }
        }
        // Ad ve hizmet seçimi (web'deki evrak formu gibi).
        .sheet(isPresented: Binding(
            get: { pendingUpload != nil },
            set: { if !$0 { pendingUpload = nil } }
        )) {
            DocumentUploadSheet(
                suggestedName: uploadName,
                services: serviceOptions,
                defaultServiceId: project.services.count == 1 ? project.services.first?.id : nil
            ) { name, serviceId in
                startUpload(name: name, serviceId: serviceId)
            }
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
            guard let kind = DocumentFileTypes.kind(of: url) else {
                errorMessage = "Yalnızca PDF, görsel, DWG/DXF, Word, Excel ve ZIP dosyaları eklenebilir."
                return
            }
            prepareUpload(PendingUpload(
                data: data,
                fileExtension: kind.fileExtension,
                contentType: kind.contentType,
                suggestedName: url.deletingPathExtension().lastPathComponent
            ))
        } catch {
            errorMessage = "Dosya okunamadı: \(error.localizedDescription)"
        }
    }

    /// Evrakı indirip uygulama içinde Quick Look ile açar.
    private func open(storagePath: String, name: String) {
        Task {
            busy = true
            defer { busy = false }
            do {
                let remote = try await store.downloadURL(storagePath: storagePath)
                let (data, _) = try await URLSession.shared.data(from: remote)
                let ext = (storagePath as NSString).pathExtension
                let safe = name.replacingOccurrences(of: "/", with: "-")
                let local = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
                let file = local.appendingPathComponent(ext.isEmpty ? safe : "\(safe).\(ext)")
                try data.write(to: file)
                #if os(macOS)
                // Quick Look DWG/DXF çizimini gösteremez; Mac'te varsayılan
                // CAD programıyla (AutoCAD, DWG FastView vb.) açılır.
                if DocumentFileTypes.isCAD(extension: ext), NSWorkspace.shared.open(file) {
                    return
                }
                #endif
                previewURL = file
            } catch {
                errorMessage = "Evrak açılamadı: \(error.localizedDescription)"
            }
        }
    }

    /// Kısa sunucu işlemi: bekleme göstergesi ve hata mesajıyla.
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

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func canEdit(_ note: ProjectNote) -> Bool {
        session.isAdmin || (note.authorUid != nil && note.authorUid == session.member?.uid)
    }

    // MARK: - Menü

    private var actionsMenu: some View {
        Menu {
            Button("Bilgileri Düzenle", systemImage: "pencil") { showEdit = true }
            Menu("Durum", systemImage: "flag.checkered") {
                Picker("Durum", selection: Binding(
                    get: { project.status },
                    set: { status in
                        run("Durum değiştirilemedi.") { _ = try await store.projectAction("setStatus", projectId: project.id, ["status": status.rawValue], fallback: "Durum değiştirilemedi.") }
                    }
                )) {
                    ForEach(ProjectStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            Menu("Öncelik", systemImage: "flag") {
                Picker("Öncelik", selection: Binding(
                    get: { project.priority },
                    set: { priority in
                        run("Öncelik değiştirilemedi.") { _ = try await store.projectAction("setPriority", projectId: project.id, ["priority": priority?.rawValue ?? ""], fallback: "Öncelik değiştirilemedi.") }
                    }
                )) {
                    Text("Belirtilmedi").tag(Priority?.none)
                    ForEach(Priority.allCases) { Text($0.label).tag(Priority?.some($0)) }
                }
            }
            Button("Ekip Ata", systemImage: "person.2") { showTeam = true }
            Button("Müellif Ata", systemImage: "person.text.rectangle") { showAuthors = true }
            if session.isAdmin {
                Divider()
                Button("Projeyi Sil", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        } label: {
            Label("İşlemler", systemImage: "ellipsis.circle")
        }
        .accessibilityLabel("Proje işlemleri")
    }

    private func prepareUpload(_ upload: PendingUpload) {
        guard upload.data.count < OfficeStore.maxDocumentBytes else {
            errorMessage = "Dosya 25 MB'tan büyük olamaz."
            return
        }
        uploadName = upload.suggestedName
        pendingUpload = upload
    }

    /// Projedeki hizmetler (evrak hizmet seçimi için).
    private var serviceOptions: [(id: String, name: String)] {
        project.services.map { ($0.id, store.serviceTypes[$0.serviceTypeId]?.name ?? "Hizmet") }
    }

    private func serviceName(_ id: String?) -> String? {
        guard let id else { return nil }
        return serviceOptions.first { $0.id == id }?.name
    }

    private func startUpload(name rawName: String, serviceId: String?) {
        guard let upload = pendingUpload else { return }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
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
                    contentType: upload.contentType,
                    projectServiceId: serviceId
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
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    StatusBadge(status: project.status)
                    if let priority = project.priority {
                        Pill(text: "\(priority.label) öncelik", color: priority.color, systemImage: "flag.fill")
                    }
                    Spacer()
                }
                Text(project.name)
                    .font(.brand(.title3, weight: .bold))
                    .foregroundStyle(Brand.ink)
                if let client = store.contact(id: project.clientId) {
                    Text(client.name)
                        .font(.brand(.subheadline))
                        .foregroundStyle(Brand.muted)
                }
                let progress = store.progress(of: project)
                let percent = store.percent(of: project)
                VStack(spacing: 6) {
                    HStack {
                        Text("İlerleme")
                            .font(.brand(.caption, weight: .medium))
                            .foregroundStyle(Brand.muted)
                        Spacer()
                        Text(progress.total > 0 ? "\(progress.done)/\(progress.total) · %\(percent)" : "%\(percent)")
                            .font(.brand(.caption, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Brand.ink)
                    }
                    BrandProgressBar(percent: percent, color: percent == 100 ? Brand.blue : Brand.orange)
                }
                if let updated = DateText.dayTime(project.updatedAt) {
                    Text("Son güncelleme: \(updated)")
                        .font(.brand(.caption))
                        .foregroundStyle(Brand.muted)
                }
            }
            .padding(.vertical, 6)
        }
        .glassRow()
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
            .glassRow()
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
                            Text(role).font(.caption).foregroundStyle(Brand.muted)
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
            .glassRow()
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
                                .foregroundStyle(Brand.muted)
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
                                        .foregroundStyle(done ? Brand.emerald : Brand.muted)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(pending)
                        .accessibilityHint(done ? "Aşamayı geri al" : "Aşamayı tamamlandı işaretle")
                    }
                } header: {
                    HStack {
                        Text(type?.name ?? "Hizmet")
                        Spacer()
                        Menu {
                            Picker("Durum", selection: Binding(
                                get: { service.status },
                                set: { status in
                                    run("Hizmet durumu değiştirilemedi.") {
                                        _ = try await store.projectAction("updateService", projectId: project.id, ["serviceId": service.id, "status": status.rawValue], fallback: "Hizmet durumu değiştirilemedi.")
                                    }
                                }
                            )) {
                                ForEach(ProjectStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            Button("Hedef Tarih", systemImage: "calendar") { editingService = service }
                            Divider()
                            Button("Hizmeti Kaldır", systemImage: "minus.circle", role: .destructive) {
                                run("Hizmet kaldırılamadı.") {
                                    _ = try await store.projectAction("removeService", projectId: project.id, ["serviceId": service.id], fallback: "Hizmet kaldırılamadı.")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.body)
                        }
                        .accessibilityLabel("\(type?.name ?? "Hizmet") işlemleri")
                    }
                }
                .glassRow()
            }
        }
    }

    @ViewBuilder
    private var addServiceSection: some View {
        let used = Set(project.services.map(\.serviceTypeId))
        let available = store.serviceTypes.values
            .filter { !used.contains($0.id) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        if !available.isEmpty {
            Section {
                Menu {
                    ForEach(available) { type in
                        Button(type.name) {
                            run("Hizmet eklenemedi.") {
                                _ = try await store.projectAction("addService", projectId: project.id, ["serviceTypeId": type.id], fallback: "Hizmet eklenemedi.")
                            }
                        }
                    }
                } label: {
                    Label("Hizmet Ekle", systemImage: "plus.circle")
                }
            }
            .glassRow()
        }
    }

    @ViewBuilder
    private var teamSection: some View {
        let team = store.members.filter { project.memberIds.contains($0.id) }
        let authors = store.professionals.filter { project.authorIds.contains($0.id) }
        Section {
            if team.isEmpty {
                Text("Atanmış kimse yok").foregroundStyle(Brand.muted)
            }
            ForEach(team) { member in
                Label(member.displayName, systemImage: "person.fill")
            }
            ForEach(authors) { author in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(author.name)
                        Text(["Müellif", author.profession].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Brand.muted)
                    }
                } icon: {
                    Image(systemName: "person.text.rectangle")
                }
            }
        } header: {
            HStack {
                Text("Ekip")
                Spacer()
                Button("Düzenle") { showTeam = true }
                    .font(.brand(.caption, weight: .semibold))
                    .buttonStyle(.borderless)
            }
        }
        .glassRow()
    }

    private var documentsSection: some View {
        Section {
            ForEach(project.documents) { document in
                HStack {
                    Image(systemName: document.isPDF ? "doc.richtext" : document.isCAD ? "pencil.and.ruler" : document.isImage ? "photo" : "doc")
                        .foregroundStyle(Brand.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(document.name)
                        HStack(spacing: 6) {
                            Text(document.kindLabel)
                            if let service = serviceName(document.projectServiceId) {
                                Text("· \(service)")
                            }
                            if let place = document.physicalLocation {
                                Text("· \(place)")
                            }
                            if let expiry = DateText.day(document.expiryDate) {
                                Text("· \(expiry) tarihine kadar")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                    }
                    Spacer()
                    if let url = document.url {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.forward.square")
                        }
                        .accessibilityLabel("\(document.name) aç")
                    } else if let path = document.storagePath {
                        Button {
                            open(storagePath: path, name: document.name)
                        } label: {
                            Image(systemName: "arrow.up.forward.square")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(document.name) aç")
                    }
                }
                .contextMenu {
                    Button("Düzenle", systemImage: "pencil") { editingDocument = document }
                    Button("Sil", systemImage: "trash", role: .destructive) { documentToDelete = document }
                }
                .swipeActions {
                    Button("Sil", systemImage: "trash", role: .destructive) { documentToDelete = document }
                    Button("Düzenle", systemImage: "pencil") { editingDocument = document }
                }
            }
            if uploading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Yükleniyor…").foregroundStyle(Brand.muted)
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
        .glassRow()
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
                        .foregroundStyle(Brand.muted)
                }
                .contextMenu {
                    if canEdit(note) {
                        Button("Düzenle", systemImage: "pencil") { noteDraft = note.text; editingNote = note }
                        Button("Sil", systemImage: "trash", role: .destructive) {
                            run("Not silinemedi.") { _ = try await store.projectAction("deleteNote", projectId: project.id, ["noteId": note.id], fallback: "Not silinemedi.") }
                        }
                    }
                }
                .swipeActions {
                    if canEdit(note) {
                        Button("Sil", systemImage: "trash", role: .destructive) {
                            run("Not silinemedi.") { _ = try await store.projectAction("deleteNote", projectId: project.id, ["noteId": note.id], fallback: "Not silinemedi.") }
                        }
                        Button("Düzenle", systemImage: "pencil") { noteDraft = note.text; editingNote = note }
                    }
                }
            }
        }
        .glassRow()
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
                            .foregroundStyle(Brand.muted)
                    }
                }
            }
            .glassRow()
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


// MARK: - Yardımcı sayfalar

struct SelectionItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
}

/// Çoklu seçim (ekip, müellif) sayfası.
struct SelectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let items: [SelectionItem]
    @State var selected: Set<String>
    var emptyText = "Liste boş."
    let onSave: (Set<String>) -> Void

    init(title: String, items: [SelectionItem], selected: Set<String>, emptyText: String = "Liste boş.", onSave: @escaping (Set<String>) -> Void) {
        self.title = title
        self.items = items
        _selected = State(initialValue: selected)
        self.emptyText = emptyText
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(items) { item in
                    Button {
                        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(Brand.ink)
                                if let subtitle = item.subtitle, !subtitle.isEmpty {
                                    Text(subtitle).font(.caption).foregroundStyle(Brand.muted)
                                }
                            }
                            Spacer()
                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(item.id) ? Brand.orange : Brand.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    .glassRow()
                    .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
                }
            }
            .brandBackground()
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView(emptyText, systemImage: "person.2")
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") { onSave(selected); dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 440)
        #endif
    }
}

/// Hizmet hedef tarihi.
struct ServiceDateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @State private var hasDate: Bool
    @State private var date: Date
    let onSave: (Date?) -> Void

    init(title: String, date: Date?, onSave: @escaping (Date?) -> Void) {
        self.title = title
        _hasDate = State(initialValue: date != nil)
        _date = State(initialValue: date ?? Date())
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Toggle("Hedef tarih var", isOn: $hasDate)
                    if hasDate {
                        DatePicker("Hedef tarih", selection: $date, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .environment(\.locale, Locale(identifier: "tr_TR"))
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
                    Button("Kaydet") { onSave(hasDate ? date : nil); dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 460)
        #endif
    }
}

/// Evrak ayrıntıları: ad, tür, fiziksel konum, geçerlilik tarihi.
struct DocumentEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let document: ProjectDocument
    let services: [(id: String, name: String)]
    let onSave: ([String: Any]) -> Void

    @State private var name: String
    @State private var serviceId: String
    @State private var kind: String
    @State private var place: String
    @State private var hasExpiry: Bool
    @State private var expiry: Date

    init(document: ProjectDocument, services: [(id: String, name: String)], onSave: @escaping ([String: Any]) -> Void) {
        self.document = document
        self.services = services
        self.onSave = onSave
        _name = State(initialValue: document.name)
        _serviceId = State(initialValue: document.projectServiceId ?? "")
        _kind = State(initialValue: document.kind ?? "DIJITAL")
        _place = State(initialValue: document.physicalLocation ?? "")
        let parsed = DateText.parse(document.expiryDate)
        _hasExpiry = State(initialValue: parsed != nil)
        _expiry = State(initialValue: parsed ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Evrak adı", text: $name)
                        if !services.isEmpty {
                            ServicePicker(services: services, selection: $serviceId)
                        }
                        Picker("Tür", selection: $kind) {
                            Text("Dijital").tag("DIJITAL")
                            Text("Fiziksel").tag("FIZIKSEL")
                            Text("Dijital + Fiziksel").tag("IKISI_DE")
                        }
                        if kind != "DIJITAL" {
                            TextField("Fiziksel konum (ör. Arşiv dolabı 3)", text: $place)
                        }
                    }
                    Section {
                        Toggle("Geçerlilik tarihi var", isOn: $hasExpiry)
                        if hasExpiry {
                            DatePicker("Geçerlilik", selection: $expiry, displayedComponents: .date)
                                .environment(\.locale, Locale(identifier: "tr_TR"))
                        }
                    } footer: {
                        Text("Süresi dolmadan önce hatırlatma gönderilir.")
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle("Evrak")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        let formatter = DateFormatter()
                        formatter.calendar = Calendar(identifier: .gregorian)
                        formatter.locale = Locale(identifier: "en_US_POSIX")
                        formatter.dateFormat = "yyyy-MM-dd"
                        onSave([
                            "name": name,
                            "projectServiceId": serviceId,
                            "kind": kind,
                            "physicalLocation": kind == "DIJITAL" ? "" : place,
                            "expiryDate": hasExpiry ? formatter.string(from: expiry) : "",
                        ])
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

/// Evrakın ait olduğu hizmet; "Genel" hizmete bağlı olmayan evraktır.
struct ServicePicker: View {
    let services: [(id: String, name: String)]
    @Binding var selection: String

    var body: some View {
        Picker("Hizmet", selection: $selection) {
            Text("Genel (hizmete bağlı değil)").tag("")
            ForEach(services, id: \.id) { service in
                Text(service.name).tag(service.id)
            }
        }
    }
}

/// Yüklenecek evrakın adı ve hizmeti.
struct DocumentUploadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let services: [(id: String, name: String)]
    let onUpload: (String, String?) -> Void

    @State private var name: String
    @State private var serviceId: String

    init(suggestedName: String, services: [(id: String, name: String)], defaultServiceId: String?, onUpload: @escaping (String, String?) -> Void) {
        self.services = services
        self.onUpload = onUpload
        _name = State(initialValue: suggestedName)
        _serviceId = State(initialValue: defaultServiceId ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Evrak adı", text: $name)
                    if !services.isEmpty {
                        ServicePicker(services: services, selection: $serviceId)
                    }
                } footer: {
                    Text(services.isEmpty
                         ? "Evrak projeye bu adla eklenecek."
                         : "Evrak seçilen hizmetin altında listelenir.")
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle("Evrak Yükle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Yükle") {
                        onUpload(name, serviceId.isEmpty ? nil : serviceId)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 260)
        #endif
    }
}
