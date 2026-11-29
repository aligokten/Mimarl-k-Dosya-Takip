import SwiftUI

/// Proje listesi ve detayı. iPad ve Mac'te iki sütun, iPhone'da gezinme yığını.
struct ProjectsView: View {
    @Environment(OfficeStore.self) private var store
    var onShowAccount: () -> Void
    var onShowNotifications: () -> Void

    @State private var search = ""
    @State private var filter: StatusFilter = .ongoing
    @State private var selection: String?

    enum StatusFilter: String, CaseIterable, Identifiable {
        case ongoing, completed, stopped, all
        var id: String { rawValue }

        var label: String {
            switch self {
            case .ongoing: return "Devam Eden"
            case .completed: return "Tamamlanan"
            case .stopped: return "Durdurulan"
            case .all: return "Tümü"
            }
        }

        func matches(_ status: ProjectStatus) -> Bool {
            switch self {
            case .ongoing: return status == .ongoing
            case .completed: return status == .completed
            case .stopped: return status == .stopped
            case .all: return true
            }
        }
    }

    private var filtered: [Project] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased(with: Locale(identifier: "tr_TR"))
        return store.projects.filter { project in
            guard filter.matches(project.status) else { return false }
            guard !query.isEmpty else { return true }
            let haystack = [
                project.name,
                store.contact(id: project.clientId)?.name,
                project.province, project.district, project.neighborhood,
                project.ada, project.parsel, project.address,
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased(with: Locale(identifier: "tr_TR"))
            return haystack.contains(query)
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if let message = store.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                ForEach(filtered) { project in
                    ProjectRow(
                        project: project,
                        clientName: store.contact(id: project.clientId)?.name,
                        percent: store.percent(of: project)
                    )
                    .tag(project.id)
                }
            }
            .overlay {
                if !store.projectsLoaded {
                    ProgressView("Projeler yükleniyor…")
                } else if filtered.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView(
                            "\(filter.label) proje yok",
                            systemImage: "folder",
                            description: Text("Durum filtresini değiştirerek diğer projeleri görebilirsiniz.")
                        )
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .navigationTitle("Projeler")
            .searchable(text: $search, prompt: "Proje, müşteri, ada/parsel")
            .toolbar {
                ToolbarItemGroup {
                    Picker("Durum", selection: $filter) {
                        ForEach(StatusFilter.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .pickerStyle(.menu)

                    NotificationsButton(action: onShowNotifications)

                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 300, ideal: 360)
            #endif
        } detail: {
            if let project = store.project(id: selection) {
                ProjectDetailView(project: project)
                    .id(project.id)
            } else {
                ContentUnavailableView(
                    "Bir proje seçin",
                    systemImage: "folder",
                    description: Text("Ayrıntılarını görmek için listeden bir proje seçin.")
                )
            }
        }
    }
}

struct ProjectRow: View {
    let project: Project
    let clientName: String?
    let percent: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let priority = project.priority, priority == .high {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(priority.color)
                        .accessibilityLabel("Yüksek öncelik")
                }
                Text(project.name)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                StatusBadge(status: project.status)
            }
            if let clientName {
                Text(clientName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            let place = [project.locationLine, project.parcelLine ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: " — ")
            if !place.isEmpty {
                Label(place, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                ProgressView(value: Double(percent), total: 100)
                    .tint(project.status.color)
                Text("%\(percent)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct StatusBadge: View {
    let status: ProjectStatus

    var body: some View {
        Text(status.label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(status.color)
            .background(status.color.opacity(0.12), in: Capsule())
    }
}
