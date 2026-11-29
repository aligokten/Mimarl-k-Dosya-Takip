import SwiftUI

/// Proje listesi ve detayı. iPad ve Mac'te iki sütun, iPhone'da gezinme yığını.
struct ProjectsView: View {
    @Environment(OfficeStore.self) private var store
    var onShowAccount: () -> Void
    var onShowNotifications: () -> Void

    @State private var search = ""
    @State private var filter: StatusFilter = .ongoing
    @State private var selection: String?
    @State private var showNewProject = false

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
                FilterBar(selection: $filter, counts: counts)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                if let message = store.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.brand(.callout))
                        .foregroundStyle(Brand.red)
                        .listRowBackground(Color.clear)
                }
                ForEach(filtered) { project in
                    ProjectRow(
                        project: project,
                        clientName: store.contact(id: project.clientId)?.name,
                        progress: store.progress(of: project),
                        isSelected: selection == project.id
                    )
                    .tag(project.id)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }
            }
            .listStyle(.plain)
            .brandBackground()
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
                    Button("Yeni Proje", systemImage: "plus") { showNewProject = true }
                    NotificationsButton(action: onShowNotifications)
                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 320, ideal: 380)
            #endif
            .sheet(isPresented: $showNewProject) {
                ProjectFormView(project: nil) { newId in
                    filter = .ongoing
                    selection = newId
                }
            }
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppBackground())
            }
        }
    }

    private var counts: [StatusFilter: Int] {
        var result: [StatusFilter: Int] = [:]
        for item in StatusFilter.allCases {
            result[item] = store.projects.filter { item.matches($0.status) }.count
        }
        return result
    }
}

/// Durum filtresi: yatay kaydırılan haplar (web: durum sütunları).
private struct FilterBar: View {
    @Binding var selection: ProjectsView.StatusFilter
    let counts: [ProjectsView.StatusFilter: Int]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ProjectsView.StatusFilter.allCases) { item in
                    let active = item == selection
                    Button {
                        selection = item
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.label)
                            Text("\(counts[item] ?? 0)")
                                .foregroundStyle(active ? Color.white.opacity(0.85) : Brand.muted)
                        }
                        .font(.brand(.subheadline, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.white : Brand.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(active ? Brand.orange : Brand.glassFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(active ? Color.clear : Brand.hairline))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// Proje kartı (web: ProjectCard).
struct ProjectRow: View {
    let project: Project
    let clientName: String?
    let progress: (done: Int, total: Int)
    var isSelected = false

    private var percent: Int {
        progress.total > 0 ? Int((Double(progress.done) / Double(progress.total) * 100).rounded()) : 0
    }

    private var barColor: Color {
        if progress.total == 0 { return Brand.slate }
        return percent == 100 ? Brand.blue : Brand.orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                let priority = project.priority ?? .medium
                Label(priority.label, systemImage: "flag.fill")
                    .font(.brand(.caption, weight: .semibold))
                    .foregroundStyle(priority.color)
                    .accessibilityLabel("\(priority.label) öncelik")
                Spacer(minLength: 8)
                StatusBadge(status: project.status)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.brand(.headline, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                Text(clientName ?? "-")
                    .font(.brand(.caption))
                    .foregroundStyle(Brand.muted)
                let place = [project.locationLine, project.parcelLine ?? ""]
                    .filter { !$0.isEmpty }
                    .joined(separator: " — ")
                if !place.isEmpty {
                    Label(place, systemImage: "mappin.and.ellipse")
                        .font(.brand(.caption))
                        .foregroundStyle(Brand.muted)
                        .lineLimit(1)
                }
            }

            VStack(spacing: 6) {
                HStack {
                    Text("İlerleme")
                        .font(.brand(.caption, weight: .medium))
                        .foregroundStyle(Brand.muted)
                    Spacer()
                    Text(progress.total > 0 ? "\(progress.done)/\(progress.total)" : "-")
                        .font(.brand(.caption, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Brand.ink)
                }
                BrandProgressBar(percent: progress.total > 0 ? max(percent, 4) : 0, color: barColor)
            }

            Rectangle().fill(Brand.hairline).frame(height: 1)

            HStack(spacing: 6) {
                if let target = DateText.day(project.nextTargetDate) {
                    Chip(text: target, systemImage: "calendar")
                }
                Chip(text: "\(project.services.count) hizmet")
                Spacer(minLength: 0)
                Chip(text: "\(project.documents.count)", systemImage: "paperclip")
                    .accessibilityLabel("\(project.documents.count) evrak")
            }
        }
        .glassCard(cornerRadius: 22, highlighted: isSelected)
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }
}

struct StatusBadge: View {
    let status: ProjectStatus

    var body: some View {
        Pill(text: status.label, color: status.color)
    }
}
