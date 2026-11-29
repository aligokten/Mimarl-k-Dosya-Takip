import SwiftUI

/// Kişi listesi (müşteri, arsa sahibi, müteahhit) ve detayı.
struct ContactsView: View {
    @Environment(OfficeStore.self) private var store
    var onShowAccount: () -> Void
    var onShowNotifications: () -> Void

    @State private var search = ""
    @State private var roleFilter: ContactRole?
    @State private var selection: String?
    @State private var editing: Contact?

    private var filtered: [Contact] {
        let locale = Locale(identifier: "tr_TR")
        let query = search.trimmingCharacters(in: .whitespaces).lowercased(with: locale)
        return store.sortedContacts.filter { contact in
            if let roleFilter, !contact.roles.contains(roleFilter) { return false }
            guard !query.isEmpty else { return true }
            return [contact.name, contact.phone, contact.email, contact.address, contact.tcNo, contact.taxNo]
                .compactMap { $0 }
                .joined(separator: " ")
                .lowercased(with: locale)
                .contains(query)
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(filtered) { contact in
                    ContactRow(contact: contact, projectCount: store.projects(for: contact.id).count)
                        .tag(contact.id)
                        .glassRow()
                }
            }
            .brandBackground()
            .overlay {
                if filtered.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView(
                            "Kişi yok",
                            systemImage: "person.2",
                            description: Text("Yeni kişi eklemek için + butonuna dokunun.")
                        )
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .navigationTitle("Kişiler")
            .searchable(text: $search, prompt: "Ad, telefon, e-posta, TC/vergi no")
            .toolbar {
                ToolbarItemGroup {
                    Picker("Rol", selection: $roleFilter) {
                        Text("Tümü").tag(ContactRole?.none)
                        ForEach(ContactRole.allCases) { role in
                            Text(role.shortLabel).tag(ContactRole?.some(role))
                        }
                    }
                    .pickerStyle(.menu)

                    Button("Yeni Kişi", systemImage: "plus") {
                        editing = Contact()
                    }

                    NotificationsButton(action: onShowNotifications)

                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 280, ideal: 320)
            #endif
        } detail: {
            NavigationStack {
                if let id = selection, let contact = store.contacts[id] {
                    ContactDetailView(contact: contact) { editing = contact }
                        .id(contact.id)
                } else {
                    ContentUnavailableView(
                        "Bir kişi seçin",
                        systemImage: "person.crop.rectangle",
                        description: Text("Ayrıntılarını görmek için listeden bir kişi seçin.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppBackground())
                }
            }
        }
        .sheet(item: $editing) { contact in
            ContactFormView(contact: contact) { savedId in
                selection = savedId
            }
        }
    }
}

struct ContactRow: View {
    let contact: Contact
    let projectCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(contact.name).font(.brand(.headline, weight: .semibold)).foregroundStyle(Brand.ink).lineLimit(1)
                Spacer(minLength: 8)
                if projectCount > 0 {
                    Label("\(projectCount)", systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                        .accessibilityLabel("\(projectCount) proje")
                }
            }
            if !contact.roles.isEmpty {
                HStack(spacing: 4) {
                    ForEach(contact.roles) { role in
                        RoleChip(role: role)
                    }
                }
            }
            if let phone = contact.phone {
                Text(phone).font(.caption).foregroundStyle(Brand.muted)
            }
        }
        .padding(.vertical, 2)
    }
}

struct RoleChip: View {
    let role: ContactRole

    var body: some View {
        Pill(text: role.shortLabel, color: role.color)
    }
}
