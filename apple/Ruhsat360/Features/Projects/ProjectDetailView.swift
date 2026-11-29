import SwiftUI

struct ProjectDetailView: View {
    @Environment(OfficeStore.self) private var store
    let project: Project
    @State private var feed = ActivityFeed()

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
                        Label {
                            Text(stage.name)
                                .foregroundStyle(done ? .secondary : .primary)
                        } icon: {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(done ? Color.green : Color.secondary)
                        }
                    }
                } header: {
                    Text(type?.name ?? "Hizmet")
                }
            }
        }
    }

    @ViewBuilder
    private var documentsSection: some View {
        if !project.documents.isEmpty {
            Section("Evraklar") {
                ForEach(project.documents) { document in
                    HStack {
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
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var notesSection: some View {
        if project.notes != nil || !project.noteList.isEmpty {
            Section("Notlar") {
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
