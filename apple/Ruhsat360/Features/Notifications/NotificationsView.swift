import SwiftUI

/// Kullanıcının bildirimleri (web panelindeki zil menüsüyle aynı kayıtlar).
struct NotificationsView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.notifications) { item in
                    if let project = store.project(id: item.projectId) {
                        NavigationLink {
                            ProjectDetailView(project: project)
                                .onAppear { store.markRead(item) }
                        } label: {
                            NotificationRow(item: item)
                        }
                    } else {
                        Button {
                            store.markRead(item)
                        } label: {
                            NotificationRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .glassRow()
            }
            .brandBackground()
            .overlay {
                if store.notifications.isEmpty {
                    ContentUnavailableView("Bildirim yok", systemImage: "bell.slash")
                }
            }
            .navigationTitle("Bildirimler")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Tümünü okundu yap") { store.markAllRead() }
                        .disabled(store.unreadCount == 0)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }
}

struct NotificationRow: View {
    let item: AppNotification

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.read ? Color.clear : Brand.orange)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Label(item.title, systemImage: item.icon)
                    .font(.subheadline.weight(item.read ? .regular : .semibold))
                Text(item.text)
                    .foregroundStyle(item.read ? .secondary : .primary)
                Text([item.byName, DateText.dayTime(item.at) ?? ""]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityHint(item.read ? "" : "Okunmadı")
    }
}

/// Araç çubuğu zil düğmesi (okunmamış varsa rozetli simge).
struct NotificationsButton: View {
    @Environment(OfficeStore.self) private var store
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: store.unreadCount > 0 ? "bell.badge.fill" : "bell")
                .symbolRenderingMode(.multicolor)
        }
        .accessibilityLabel(store.unreadCount > 0 ? "Bildirimler, \(store.unreadCount) okunmamış" : "Bildirimler")
    }
}
