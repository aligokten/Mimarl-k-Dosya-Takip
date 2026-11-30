import SwiftUI

/// Genel arama (web: GlobalSearch) — projeler, kişiler, uzmanlar.
struct SearchView: View {
    @Environment(OfficeStore.self) private var store
    @State private var query = ""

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
            Self.fold([$0.name, $0.role.label, $0.profession, $0.company].compactMap { $0 }.joined(separator: " ")).contains(normalized)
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
                            NavigationLink(value: ProfessionalRoute(id: item.id)) {
                                ProfessionalRow(professional: item)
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
            .navigationDestination(for: ProfessionalRoute.self) { route in
                ProfessionalRouteView(id: route.id)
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

struct ProfessionalRoute: Hashable { let id: String }

/// Aramadan açılan uzman kartı (düzenleme formu sayfa olarak açılır).
struct ProfessionalRouteView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var editing: Professional?

    var body: some View {
        if let pro = store.professionals.first(where: { $0.id == id }) {
            ProfessionalDetailView(professional: pro, onEdit: { editing = pro }, onDeleted: { dismiss() })
                .sheet(item: $editing) { ProfessionalFormView(professional: $0) }
        } else {
            ContentUnavailableView("Uzman bulunamadı", systemImage: "person.crop.rectangle")
        }
    }
}
