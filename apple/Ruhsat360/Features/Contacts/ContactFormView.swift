import SwiftUI

/// Kişi ekleme / düzenleme formu (web panelindeki alanlar).
struct ContactFormView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Contact
    @State private var hasPoaExpiry: Bool
    @State private var poaExpiry: Date
    @State private var saving = false
    @State private var errorMessage: String?
    var onSaved: (String) -> Void

    init(contact: Contact, onSaved: @escaping (String) -> Void) {
        _draft = State(initialValue: contact)
        let expiry = DateText.parse(contact.poaExpiryDate)
        _hasPoaExpiry = State(initialValue: expiry != nil)
        _poaExpiry = State(initialValue: expiry ?? Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date())
        self.onSaved = onSaved
    }

    private var isNew: Bool { draft.id.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    TextField("Ad Soyad / Unvan", text: $draft.name)
                        #if os(iOS)
                        .textContentType(.name)
                        #endif
                }
                Section("Rol") {
                    ForEach(ContactRole.allCases) { role in
                        Toggle(role.label, isOn: roleBinding(role))
                    }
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
                    TextField("Adres", text: optional(\.address), axis: .vertical)
                        .lineLimit(1...3)
                }
                Section("Kimlik") {
                    TextField("TC Kimlik No", text: optional(\.tcNo))
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    TextField("Vergi No", text: optional(\.taxNo))
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }
                Section("Vekaletname") {
                    TextField("Yevmiye No", text: optional(\.poaNo))
                    TextField("Noter", text: optional(\.notaryName))
                    Toggle("Geçerlilik tarihi var", isOn: $hasPoaExpiry)
                    if hasPoaExpiry {
                        DatePicker("Geçerlilik", selection: $poaExpiry, displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: "tr_TR"))
                    }
                }
                Section("Notlar") {
                    TextField("Not", text: optional(\.notes), axis: .vertical)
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
            .navigationTitle(isNew ? "Yeni Kişi" : "Kişiyi Düzenle")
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
        var contact = draft
        contact.poaExpiryDate = hasPoaExpiry ? Self.dayString(poaExpiry) : nil
        saving = true
        errorMessage = nil
        Task {
            do {
                let id = try await store.saveContact(contact)
                onSaved(id)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }

    /// Web panelindeki <input type="date"> biçimi: yyyy-MM-dd
    private static func dayString(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func roleBinding(_ role: ContactRole) -> Binding<Bool> {
        Binding(
            get: { draft.roles.contains(role) },
            set: { isOn in
                if isOn {
                    if !draft.roles.contains(role) { draft.roles.append(role) }
                } else {
                    draft.roles.removeAll { $0 == role }
                }
            }
        )
    }

    /// İsteğe bağlı metin alanı için bağlama (boş metin = nil).
    private func optional(_ keyPath: WritableKeyPath<Contact, String?>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: keyPath] ?? "" },
            set: { draft[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
        )
    }
}
