import SwiftUI

struct ContactDetailView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var poaError: String?
    let contact: Contact
    var onEdit: () -> Void

    var body: some View {
        List {
            Group {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(contact.name).font(.brand(.title2, weight: .bold)).foregroundStyle(Brand.ink)
                    if !contact.roles.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(contact.roles) { RoleChip(role: $0) }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            communicationSection
            identitySection
            poaSection

            if let notes = contact.notes {
                Section("Notlar") { Text(notes) }
            }

            let related = store.projects(for: contact.id)
            if !related.isEmpty {
                Section("Projeler") {
                    ForEach(related) { project in
                        NavigationLink {
                            ProjectDetailView(project: project)
                        } label: {
                            ProjectRow(project: project, clientName: nil, progress: store.progress(of: project))
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
            }
            .glassRow()
        }
        .brandBackground()
        .navigationTitle(contact.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Düzenle", systemImage: "pencil", action: onEdit)
            }
        }
    }

    @ViewBuilder
    private var communicationSection: some View {
        if contact.phone != nil || contact.email != nil || contact.address != nil {
            Section("İletişim") {
                if let phone = contact.phone {
                    actionRow("Telefon", phone, url: contact.phoneURL, icon: "phone.fill")
                }
                if let email = contact.email {
                    actionRow("E-posta", email, url: contact.emailURL, icon: "envelope.fill")
                }
                if let address = contact.address {
                    actionRow("Adres", address, url: contact.mapsURL, icon: "map.fill")
                }
            }
        }
    }

    @ViewBuilder
    private var identitySection: some View {
        if contact.tcNo != nil || contact.taxNo != nil {
            Section("Kimlik") {
                if let tcNo = contact.tcNo { LabeledContent("TC Kimlik No", value: tcNo) }
                if let taxNo = contact.taxNo { LabeledContent("Vergi No", value: taxNo) }
            }
        }
    }

    @ViewBuilder
    private var poaSection: some View {
        if contact.poaNo != nil || contact.poaDate != nil || contact.poaExpiryDate != nil || contact.notaryName != nil || contact.poaStoragePath != nil {
            Section("Vekaletname") {
                if let poaNo = contact.poaNo { LabeledContent("Yevmiye No", value: poaNo) }
                if let date = DateText.day(contact.poaDate) { LabeledContent("Tarih", value: date) }
                if let notary = contact.notaryName { LabeledContent("Noter", value: notary) }
                if let expiry = DateText.day(contact.poaExpiryDate) {
                    LabeledContent("Geçerlilik", value: expiry)
                    if let days = contact.poaDaysLeft {
                        poaWarning(days)
                    }
                }
                if let path = contact.poaStoragePath {
                    // Bağlantı her açılışta Storage kurallarıyla (ofis üyeliği) alınır.
                    Button {
                        Task {
                            do {
                                openURL(try await store.downloadURL(storagePath: path))
                            } catch {
                                poaError = "Vekaletname açılamadı."
                            }
                        }
                    } label: {
                        Label("Vekaletnameyi aç", systemImage: "doc.richtext")
                    }
                    if let poaError {
                        Text(poaError).font(.caption).foregroundStyle(.red)
                    }
                } else if let url = contact.poaUrl.flatMap(URL.init(string:)), url.scheme == "https" {
                    Link(destination: url) {
                        Label("Vekaletnameyi aç", systemImage: "doc.richtext")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func poaWarning(_ days: Int) -> some View {
        if days < 0 {
            Label("Vekaletnamenin süresi \(-days) gün önce doldu.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else if days <= 30 {
            Label("Vekaletnamenin süresi \(days) gün içinde doluyor.", systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(.orange)
        }
    }

    private func actionRow(_ title: String, _ value: String, url: URL?, icon: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(Brand.muted)
                Text(value).textSelection(.enabled)
            }
            Spacer()
            if let url {
                Link(destination: url) {
                    Image(systemName: icon)
                }
                .accessibilityLabel(title)
            }
        }
    }
}
