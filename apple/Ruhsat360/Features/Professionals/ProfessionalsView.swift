import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Uzmanlar (müellif, fenni mesul, müteahhit…) — web: Uzmanlar sayfası.
struct ProfessionalsView: View {
    @Environment(OfficeStore.self) private var store
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}
    var embedded = false

    @State private var search = ""
    @State private var roleFilter: ProfessionalRole?
    @State private var selection: String?
    @State private var editing: Professional?

    private var filtered: [Professional] {
        let locale = Locale(identifier: "tr_TR")
        let query = search.trimmingCharacters(in: .whitespaces).lowercased(with: locale)
        return store.professionals.filter { pro in
            if let roleFilter, pro.role != roleFilter { return false }
            guard !query.isEmpty else { return true }
            return [pro.name, pro.role.label, pro.profession, pro.company, pro.phone, pro.email, pro.odaSicilNo]
                .compactMap { $0 }
                .joined(separator: " ")
                .lowercased(with: locale)
                .contains(query)
        }
    }

    var body: some View {
        if embedded {
            embeddedList
        } else {
            splitView
        }
    }

    /// iPhone ana sayfasından açılan düz liste (üst yığında detaya iter).
    private var embeddedList: some View {
        List {
            ForEach(filtered) { pro in
                NavigationLink {
                    ProfessionalRouteView(id: pro.id)
                } label: {
                    ProfessionalRow(professional: pro, projectCount: projectCount(pro.id))
                }
                .glassRow()
            }
        }
        .brandBackground()
        .overlay {
            if filtered.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("Uzman yok", systemImage: "person.badge.shield.checkmark",
                                           description: Text("Müellif ve fenni mesulleri + ile ekleyin."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle("Uzmanlar")
        .searchable(text: $search, prompt: "Ad, meslek, firma, sicil no")
        .toolbar {
            ToolbarItemGroup {
                rolePicker
                Button("Yeni Uzman", systemImage: "plus") { editing = .empty() }
            }
        }
        .sheet(item: $editing) { pro in
            ProfessionalFormView(professional: pro)
        }
    }

    private var rolePicker: some View {
        Picker("Rol", selection: $roleFilter) {
            Text("Tümü").tag(ProfessionalRole?.none)
            ForEach(ProfessionalRole.allCases) { Text($0.label).tag(ProfessionalRole?.some($0)) }
        }
        .pickerStyle(.menu)
    }

    private var splitView: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(filtered) { pro in
                    ProfessionalRow(professional: pro, projectCount: projectCount(pro.id))
                        .tag(pro.id)
                        .glassRow()
                }
            }
            .brandBackground()
            .overlay {
                if filtered.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("Uzman yok", systemImage: "person.badge.shield.checkmark",
                                               description: Text("Müellif ve fenni mesulleri + ile ekleyin."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .navigationTitle("Uzmanlar")
            .searchable(text: $search, prompt: "Ad, meslek, firma, sicil no")
            .toolbar {
                ToolbarItemGroup {
                    rolePicker
                    Button("Yeni Uzman", systemImage: "plus") { editing = .empty() }
                    NotificationsButton(action: onShowNotifications)
                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 280, ideal: 320)
            #endif
        } detail: {
            NavigationStack {
                if let id = selection, let pro = store.professionals.first(where: { $0.id == id }) {
                    ProfessionalDetailView(professional: pro, onEdit: { editing = pro }, onDeleted: { selection = nil })
                        .id(pro.id)
                } else {
                    ContentUnavailableView("Bir uzman seçin", systemImage: "person.crop.rectangle",
                                           description: Text("Ayrıntılarını görmek için listeden bir uzman seçin."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppBackground())
                }
            }
            .navigationDestination(for: ProjectRoute.self) { route in
                if let project = store.project(id: route.id) {
                    ProjectDetailView(project: project)
                } else {
                    ContentUnavailableView("Proje bulunamadı", systemImage: "folder")
                }
            }
        }
        .sheet(item: $editing) { pro in
            ProfessionalFormView(professional: pro) { selection = $0 }
        }
    }

    private func projectCount(_ id: String) -> Int {
        store.projects.filter { $0.authorIds.contains(id) }.count
    }
}

struct ProfessionalRow: View {
    let professional: Professional
    var projectCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(professional.name).font(.brand(.headline, weight: .semibold)).foregroundStyle(Brand.ink).lineLimit(1)
                Spacer(minLength: 8)
                if projectCount > 0 {
                    Label("\(projectCount)", systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                        .accessibilityLabel("\(projectCount) proje")
                }
            }
            Text(professional.subtitle).font(.caption).foregroundStyle(Brand.muted).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

/// Uzman kartı: bilgiler, müellifi olduğu projeler, taahhütname.
struct ProfessionalDetailView: View {
    @Environment(OfficeStore.self) private var store
    let professional: Professional
    var onEdit: (() -> Void)?
    var onDeleted: (() -> Void)?

    @State private var confirmDelete = false
    @State private var showTaahhutname = false
    @State private var errorMessage: String?

    private var projects: [Project] {
        store.projects.filter { $0.authorIds.contains(professional.id) }
    }

    var body: some View {
        List {
            Group {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(professional.name).font(.brand(.title2, weight: .bold)).foregroundStyle(Brand.ink)
                    Text(professional.subtitle).font(.subheadline).foregroundStyle(Brand.muted)
                }
                .padding(.vertical, 4)
            }
            Section("İletişim") {
                if let phone = professional.phone {
                    LinkRow(title: "Telefon", value: phone, url: URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })"))
                }
                if let email = professional.email {
                    LinkRow(title: "E-posta", value: email, url: URL(string: "mailto:\(email)"))
                }
                if let address = professional.address { CopyRow(title: "Adres", value: address) }
                if professional.phone == nil && professional.email == nil && professional.address == nil {
                    Text("İletişim bilgisi yok").foregroundStyle(Brand.muted)
                }
            }
            Section("Kimlik ve sicil") {
                CopyRow(title: "TC Kimlik No", value: professional.tcNo)
                CopyRow(title: "Oda sicil no", value: professional.odaSicilNo)
                CopyRow(title: "Büro tescil no", value: professional.buroTescilNo)
            }
            if let notes = professional.notes {
                Section("Notlar") { Text(notes).textSelection(.enabled) }
            }
            Section("Müellifi olduğu projeler") {
                if projects.isEmpty {
                    Text("Henüz bir projeye bağlı değil. Proje detayında Müellifler'den eklenir.")
                        .font(.footnote).foregroundStyle(Brand.muted)
                } else {
                    ForEach(projects) { project in
                        NavigationLink(value: ProjectRoute(id: project.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name)
                                Text(project.locationLine).font(.caption).foregroundStyle(Brand.muted)
                            }
                        }
                    }
                }
            }
            Section {
                Button("Taahhütname Oluştur", systemImage: "doc.badge.plus") { showTaahhutname = true }
                if let errorMessage { Text(errorMessage).foregroundStyle(Brand.red) }
            }
            }
            .glassRow()
        }
        .brandBackground()
        .navigationTitle(professional.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup {
                if let onEdit { Button("Düzenle", systemImage: "pencil", action: onEdit) }
                Button("Sil", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .confirmationDialog("\(professional.name) silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Sil", role: .destructive) { delete() }
        } message: {
            Text(projects.isEmpty ? "Bu işlem geri alınamaz." : "\(projects.count) projede müellif olarak görünüyor. Bu işlem geri alınamaz.")
        }
        .sheet(isPresented: $showTaahhutname) {
            TemplatePickerView(professional: professional)
        }
    }

    private func delete() {
        Task {
            do {
                try await store.deleteProfessional(id: professional.id)
                onDeleted?()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct CopyRow: View {
    let title: String
    let value: String?

    var body: some View {
        if let value {
            LabeledContent(title) {
                Text(value).textSelection(.enabled).multilineTextAlignment(.trailing)
            }
            .contextMenu {
                Button("Kopyala", systemImage: "doc.on.doc") { Clipboard.copy(value) }
            }
        }
    }
}

private struct LinkRow: View {
    let title: String
    let value: String
    let url: URL?

    var body: some View {
        LabeledContent(title) {
            if let url {
                Link(value, destination: url)
            } else {
                Text(value)
            }
        }
        .contextMenu {
            Button("Kopyala", systemImage: "doc.on.doc") { Clipboard.copy(value) }
        }
    }
}

/// Uzman ekleme / düzenleme.
struct ProfessionalFormView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Professional
    @State private var saving = false
    @State private var errorMessage: String?
    var onSaved: (String) -> Void

    init(professional: Professional, onSaved: @escaping (String) -> Void = { _ in }) {
        _draft = State(initialValue: professional)
        self.onSaved = onSaved
    }

    private var isNew: Bool { draft.id.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Ad Soyad", text: $draft.name)
                            #if os(iOS)
                            .textContentType(.name)
                            #endif
                        Picker("Rol", selection: $draft.role) {
                            ForEach(ProfessionalRole.allCases) { Text($0.label).tag($0) }
                        }
                        TextField("Meslek (ör. İnşaat Mühendisi)", text: optional(\.profession))
                        TextField("Firma", text: optional(\.company))
                    }
                    Section("Kimlik ve sicil") {
                        TextField("TC Kimlik No", text: optional(\.tcNo))
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                        TextField("Oda sicil no", text: optional(\.odaSicilNo))
                        TextField("Büro tescil no", text: optional(\.buroTescilNo))
                    }
                    Section("İletişim") {
                        TextField("Telefon", text: optional(\.phone))
                            #if os(iOS)
                            .textContentType(.telephoneNumber)
                            .keyboardType(.phonePad)
                            #endif
                        TextField("E-posta", text: optional(\.email))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            #endif
                        TextField("Adres", text: optional(\.address), axis: .vertical).lineLimit(1...3)
                    }
                    Section("Notlar") {
                        TextField("Notlar", text: optional(\.notes), axis: .vertical).lineLimit(2...6)
                    }
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(Brand.red) }
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle(isNew ? "Yeni Uzman" : "Uzmanı Düzenle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Kaydet", action: save)
                            .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(saving)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }

    private func save() {
        saving = true
        errorMessage = nil
        Task {
            do {
                let id = try await store.saveProfessional(draft)
                onSaved(id)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }

    private func optional(_ keyPath: WritableKeyPath<Professional, String?>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: keyPath] ?? "" },
            set: { draft[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
        )
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
