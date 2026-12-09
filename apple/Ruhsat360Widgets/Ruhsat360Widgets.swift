import SwiftUI
import WidgetKit

// MARK: - Zaman çizelgesi

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = context.isPreview ? (WidgetSnapshotStore.load() ?? .sample) : (WidgetSnapshotStore.load() ?? .signedOut)
        completion(SnapshotEntry(date: Date(), snapshot: snapshot))
    }

    /// Veri uygulama açıkken güncellenir (WidgetCenter yenilemesi). Kalan gün
    /// sayıları uygulama açılmasa da doğru kalsın diye her gece yarısı için
    /// ayrı kayıt üretilir.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.load() ?? .signedOut
        let now = Date()
        var entries = [SnapshotEntry(date: now, snapshot: snapshot)]
        var day = Calendar.current.startOfDay(for: now)
        for _ in 0..<7 {
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
            entries.append(SnapshotEntry(date: day, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Renkler

enum WidgetBrand {
    static let orange = Color(red: 1.0, green: 0x6D / 255.0, blue: 0x29 / 255.0)
    static let amber = Color(red: 0.98, green: 0.75, blue: 0.14)
    static let red = Color(red: 0.97, green: 0.44, blue: 0.44)
    static let violet = Color(red: 0.77, green: 0.71, blue: 0.99)
    static let background = LinearGradient(
        colors: [Color(red: 0x24 / 255, green: 0x1B / 255, blue: 0x18 / 255), Color(red: 0x16 / 255, green: 0x13 / 255, blue: 0x16 / 255)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static func dayColor(_ days: Int) -> Color {
        days < 0 ? red : days <= 7 ? amber : .secondary
    }

    static func icon(_ kind: WidgetSnapshot.Due.Kind) -> String {
        switch kind {
        case .serviceTarget: return "checkmark.circle"
        case .documentExpiry: return "doc.badge.clock"
        case .poaExpiry: return "signature"
        }
    }
}

// MARK: - Ortak parçalar

private struct Header: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        HStack(spacing: 6) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(snapshot.officeName.isEmpty ? "Ruhsat360" : snapshot.officeName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

private struct SignedOutView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Spacer(minLength: 0)
            Text("Ruhsat360")
                .font(.headline)
            Text("Özet için uygulamada oturum açın.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct DueRow: View {
    let due: WidgetSnapshot.Due
    let today: Date
    var compact = false

    var body: some View {
        let days = WidgetDay.daysLeft(due.dayKey, from: today)
        HStack(spacing: 8) {
            Image(systemName: WidgetBrand.icon(due.kind))
                .font(.caption)
                .foregroundStyle(WidgetBrand.orange)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(due.title)
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
                if !compact {
                    Text(due.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let days {
                Text(WidgetDay.label(days))
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(WidgetBrand.dayColor(days))
                    .lineLimit(1)
            }
        }
    }
}

private struct NoticeRow: View {
    let notice: WidgetSnapshot.Notice
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(notice.read ? Color.secondary.opacity(0.4) : WidgetBrand.orange)
                .frame(width: 6, height: 6)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 0) {
                Text(notice.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(notice.text)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let at = notice.at {
                Text(at, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: 70, alignment: .trailing)
            }
        }
    }
}

private struct SectionTitle: View {
    let title: String
    let systemImage: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(title)
            Spacer(minLength: 0)
            if let trailing { Text(trailing).monospacedDigit() }
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(WidgetBrand.orange)
        .textCase(.uppercase)
    }
}

private struct EmptyLine: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

// MARK: - Özet widget'ı (bildirimler + yaklaşan işler)

struct SummaryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let snapshot = entry.snapshot
        Group {
            if !snapshot.signedIn {
                switch family {
                case .accessoryCircular, .accessoryRectangular, .accessoryInline:
                    Text("Ruhsat360")
                default:
                    SignedOutView()
                }
            } else {
                content(snapshot)
            }
        }
        .widgetURL(snapshot.unreadCount > 0 ? WidgetLink.notifications : WidgetLink.home)
    }

    @ViewBuilder
    private func content(_ snapshot: WidgetSnapshot) -> some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: snapshot.unreadCount > 0 ? "bell.badge.fill" : "bell")
                        .font(.caption)
                    Text("\(snapshot.unreadCount)")
                        .font(.title3.weight(.bold).monospacedDigit())
                }
            }
            .widgetAccentable()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("\(snapshot.unreadCount) okunmamış", systemImage: "bell.fill")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                if let due = snapshot.dues.first {
                    Text(due.title).font(.caption.weight(.semibold)).lineLimit(1)
                    if let days = WidgetDay.daysLeft(due.dayKey, from: entry.date) {
                        Text("\(due.subtitle) · \(WidgetDay.label(days))").font(.caption2).lineLimit(1)
                    }
                } else {
                    Text("Yaklaşan iş yok").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            if let due = snapshot.dues.first, let days = WidgetDay.daysLeft(due.dayKey, from: entry.date) {
                Text("\(snapshot.unreadCount) bildirim · \(due.title) \(WidgetDay.label(days).lowercased())")
            } else {
                Text("\(snapshot.unreadCount) okunmamış bildirim")
            }
        case .systemSmall:
            small(snapshot)
        case .systemMedium:
            medium(snapshot)
        default:
            large(snapshot)
        }
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Header(snapshot: snapshot)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(snapshot.unreadCount)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(snapshot.unreadCount > 0 ? WidgetBrand.orange : .primary)
                Image(systemName: "bell.fill").font(.caption).foregroundStyle(.secondary)
            }
            Text("okunmamış bildirim").font(.caption2).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let due = snapshot.dues.first {
                DueRow(due: due, today: entry.date, compact: true)
            } else {
                EmptyLine(text: "Yaklaşan iş yok")
            }
        }
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Header(snapshot: snapshot)
                Spacer(minLength: 0)
                Text("\(snapshot.unreadCount)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(snapshot.unreadCount > 0 ? WidgetBrand.orange : .primary)
                Text("okunmamış bildirim").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Label("\(snapshot.openTodoCount) yapılacak", systemImage: "checklist")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 104, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Yaklaşan işler", systemImage: "calendar")
                if snapshot.dues.isEmpty {
                    EmptyLine(text: "Hedef tarihi yaklaşan iş yok.")
                }
                ForEach(snapshot.dues.prefix(3)) { due in
                    link(for: due) { DueRow(due: due, today: entry.date, compact: true) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func large(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Header(snapshot: snapshot)
            SectionTitle(title: "Bildirimler", systemImage: "bell", trailing: snapshot.unreadCount > 0 ? "\(snapshot.unreadCount) yeni" : nil)
            if snapshot.notices.isEmpty {
                EmptyLine(text: "Bildirim yok.")
            }
            ForEach(snapshot.notices.prefix(3)) { notice in
                Link(destination: WidgetLink.notifications) { NoticeRow(notice: notice) }
            }
            Divider()
            SectionTitle(title: "Yaklaşan işler", systemImage: "calendar")
            if snapshot.dues.isEmpty {
                EmptyLine(text: "Hedef tarihi yaklaşan iş yok.")
            }
            ForEach(snapshot.dues.prefix(4)) { due in
                link(for: due) { DueRow(due: due, today: entry.date) }
            }
            if !snapshot.todos.isEmpty {
                Divider()
                SectionTitle(title: "Yapılacaklar", systemImage: "checklist", trailing: "\(snapshot.openTodoCount)")
                ForEach(Array(snapshot.todos.prefix(2).enumerated()), id: \.offset) { _, todo in
                    Label(todo, systemImage: "circle")
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func link<Content: View>(for due: WidgetSnapshot.Due, @ViewBuilder content: () -> Content) -> some View {
        if let projectId = due.projectId {
            Link(destination: WidgetLink.project(projectId)) { content() }
        } else {
            content()
        }
    }
}

struct SummaryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshotStore.widgetKind, provider: SnapshotProvider()) { entry in
            SummaryWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBrand.background }
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("Ruhsat360 Özet")
        .description("Okunmamış bildirimler, yaklaşan işler ve yapılacaklar.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

// MARK: - Yaklaşan işler widget'ı

struct UpcomingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let snapshot = entry.snapshot
        Group {
            if !snapshot.signedIn {
                SignedOutView()
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Header(snapshot: snapshot)
                    SectionTitle(title: "Yaklaşan işler ve süreler", systemImage: "calendar")
                    if snapshot.dues.isEmpty {
                        EmptyLine(text: "Hedef tarihi ya da süresi yaklaşan iş yok.")
                    }
                    ForEach(snapshot.dues.prefix(family == .systemLarge ? 8 : 3)) { due in
                        if let projectId = due.projectId {
                            Link(destination: WidgetLink.project(projectId)) {
                                DueRow(due: due, today: entry.date, compact: family != .systemLarge)
                            }
                        } else {
                            DueRow(due: due, today: entry.date, compact: family != .systemLarge)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .widgetURL(WidgetLink.home)
    }
}

struct UpcomingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshotStore.upcomingKind, provider: SnapshotProvider()) { entry in
            UpcomingWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBrand.background }
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("Yaklaşan İşler")
        .description("Hizmet hedef tarihleri, evrak ve vekaletname süreleri.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct Ruhsat360WidgetBundle: WidgetBundle {
    var body: some Widget {
        SummaryWidget()
        UpcomingWidget()
    }
}

#Preview("Özet orta", as: .systemMedium) {
    SummaryWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Yaklaşan büyük", as: .systemLarge) {
    UpcomingWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}
