import SwiftUI

/// Genel arama (web: GlobalSearch) — projeler, kişiler, uzmanlar.
struct SearchView: View {
    @Environment(OfficeStore.self) private var store
    @State private var query = ""
    @State private var professional: Professional?

    private var normalized: String { Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private var projectHits: [Project] {
        guard !normalized.isEmpty else { return [] }
        return store.projects.filter { project in
            let haystack = [project.name, store.contact(id: project.clientId)?.name, project.province, project.district,
                            project.neighborhood, project.ada, project.parsel, project.address]
                .compactMap { $0 }.joined(separator: " ")
            return Self.fold(haystack).contains(normalized)
        }
    }

    private var contactHits: [Contact] {
        guard !normalized.isEmpty else { return [] }
        return store.sortedContacts.filter { contact in
            Self.fold([contact.name, contact.phone, contact.email, contact.address].compactMap { $0 }.joined(separator: " "))
                .contains(normalized)
        }
    }

    private var professionalHits: [Professional] {
        guard !normalized.isEmpty else { return [] }
        return store.professionals.filter {
            Self.fold([$0.name, $0.profession, $0.company].compactMap { $0 }.joined(separator: " ")).contains(normalized)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !projectHits.isEmpty {
                    Section("Projeler") {
                        ForEach(projectHits) { project in
                            NavigationLink(value: ProjectRoute(id: project.id)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.name).foregroundStyle(Brand.ink)
                                    Text([store.contact(id: project.clientId)?.name, project.locationLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(Brand.muted)
                                }
                            }
                            .glassRow()
                        }
                    }
                }
                if !contactHits.isEmpty {
                    Section("Kişiler") {
                        ForEach(contactHits) { contact in
                            NavigationLink(value: ContactRoute(id: contact.id)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(contact.name).foregroundStyle(Brand.ink)
                                    Text(contact.roles.map(\.shortLabel).joined(separator: ", "))
                                        .font(.caption).foregroundStyle(Brand.muted)
                                }
                            }
                            .glassRow()
                        }
                    }
                }
                if !professionalHits.isEmpty {
                    Section("Uzmanlar") {
                        ForEach(professionalHits) { item in
                            Button { professional = item } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).foregroundStyle(Brand.ink)
                                    Text([item.profession, item.company].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(Brand.muted)
                                }
                            }
                            .glassRow()
                        }
                    }
                }
            }
            .brandBackground()
            .overlay {
                if normalized.isEmpty {
                    ContentUnavailableView(
                        "Ofiste ara",
                        systemImage: "magnifyingglass",
                        description: Text("Proje, müşteri, ada/parsel, kişi ya da uzman adıyla arayın.")
                    )
                } else if projectHits.isEmpty && contactHits.isEmpty && professionalHits.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("Ara")
            .searchable(text: $query, prompt: "Proje, kişi, uzman")
            .navigationDestination(for: ProjectRoute.self) { route in
                if let project = store.project(id: route.id) { ProjectDetailView(project: project) }
            }
            .navigationDestination(for: ContactRoute.self) { route in
                ContactRouteView(id: route.id)
            }
            .sheet(item: $professional) { item in
                ProfessionalSheet(professional: item)
            }
        }
    }

    /// Türkçe büyük/küçük harf ve aksan duyarsız karşılaştırma.
    static func fold(_ text: String) -> String {
        text.lowercased(with: Locale(identifier: "tr_TR"))
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
    }
}

/// Uzman özet kartı (ayrıntılı uzman sayfası Faz 6'da).
struct ProfessionalSheet: View {
    @Environment(\.dismiss) private var dismiss
    let professional: Professional

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Ad", value: professional.name)
                    if let profession = professional.profession { LabeledContent("Meslek", value: profession) }
                    if let company = professional.company { LabeledContent("Firma", value: company) }
                }
                .glassRow()
            }
            .brandBackground()
            .navigationTitle("Uzman")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Kapat") { dismiss() } } }
        }
    }
}
