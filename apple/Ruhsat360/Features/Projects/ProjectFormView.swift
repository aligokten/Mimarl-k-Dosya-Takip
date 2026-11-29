import SwiftUI

/// Yeni proje ve proje bilgilerini düzenleme (web: ProjectForm ile aynı alanlar).
struct ProjectFormView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Düzenlenen proje; nil ise yeni proje.
    let project: Project?
    var onSaved: (String) -> Void = { _ in }

    @State private var draft: ProjectDraft
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var newContactRole: ContactRole?

    init(project: Project?, onSaved: @escaping (String) -> Void = { _ in }) {
        self.project = project
        self.onSaved = onSaved
        _draft = State(initialValue: project.map(ProjectDraft.init(project:)) ?? ProjectDraft())
    }

    private var isNew: Bool { project == nil }

    private var sortedContacts: [Contact] { store.sortedContacts }

    private var sortedTypes: [ServiceType] {
        store.serviceTypes.values.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.clientId.isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Proje adı", text: $draft.name)
                        Picker("Öncelik", selection: $draft.priority) {
                            Text("Belirtilmedi").tag(Priority?.none)
                            ForEach(Priority.allCases) { item in
                                Text(item.label).tag(Priority?.some(item))
                            }
                        }
                    }

                    Section {
                        contactPicker("Müşteri / İş Sahibi", selection: $draft.clientId, required: true, role: .client)
                        contactPicker("Arsa Sahibi", selection: $draft.landOwnerId, required: false, role: .landOwner)
                        contactPicker("Müteahhit", selection: $draft.contractorId, required: false, role: .contractor)
                    } header: {
                        Text("Kişiler")
                    } footer: {
                        if sortedContacts.isEmpty {
                            Text("Önce Kişiler sekmesinden müşteri ekleyin ya da aşağıdaki düğmeyle yeni kişi oluşturun.")
                        }
                    }

                    Section("Konum") {
                        TextField("İl", text: $draft.province)
                        TextField("İlçe", text: $draft.district)
                        TextField("Mahalle", text: $draft.neighborhood)
                        TextField("Ada", text: $draft.ada)
                        TextField("Parsel", text: $draft.parsel)
                        TextField("Pafta", text: $draft.pafta)
                        TextField("Adres", text: $draft.address, axis: .vertical)
                            .lineLimit(1...3)
                    }

                    if isNew && !sortedTypes.isEmpty {
                        Section("Hizmetler") {
                            ForEach(sortedTypes) { type in
                                Toggle(type.name, isOn: Binding(
                                    get: { draft.serviceTypeIds.contains(type.id) },
                                    set: { on in
                                        if on { draft.serviceTypeIds.insert(type.id) } else { draft.serviceTypeIds.remove(type.id) }
                                    }
                                ))
                            }
                        }
                    }

                    Section("Açıklama") {
                        TextField("Proje hakkında not", text: $draft.notes, axis: .vertical)
                            .lineLimit(2...6)
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(Brand.red)
                        }
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle(isNew ? "Yeni Proje" : "Projeyi Düzenle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Kaydet", action: save).disabled(!canSave)
                    }
                }
            }
            .sheet(item: $newContactRole) { role in
                ContactFormView(contact: Self.blankContact(role)) { savedId in
                    switch role {
                    case .client: draft.clientId = savedId
                    case .landOwner: draft.landOwnerId = savedId
                    case .contractor: draft.contractorId = savedId
                    }
                }
            }
            .interactiveDismissDisabled(saving)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 600)
        #endif
    }

    @ViewBuilder
    private func contactPicker(_ title: String, selection: Binding<String>, required: Bool, role: ContactRole) -> some View {
        Picker(title, selection: selection) {
            Text(required ? "Seçin" : "Yok").tag("")
            ForEach(sortedContacts) { contact in
                Text(contact.name).tag(contact.id)
            }
        }
        Button("Yeni \(role.shortLabel.lowercased(with: Locale(identifier: "tr_TR"))) ekle", systemImage: "person.badge.plus") {
            newContactRole = role
        }
        .font(.brand(.footnote))
    }

    private static func blankContact(_ role: ContactRole) -> Contact {
        var contact = Contact()
        contact.roles = [role]
        return contact
    }

    private func save() {
        guard canSave else { return }
        saving = true
        errorMessage = nil
        Task {
            do {
                if let project {
                    try await store.updateProject(project.id, draft: draft)
                    onSaved(project.id)
                } else {
                    let id = try await store.createProject(draft)
                    onSaved(id)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }
}
