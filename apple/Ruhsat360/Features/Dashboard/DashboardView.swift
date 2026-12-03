import SwiftUI
import Charts

/// Ana sayfa (web: Proje Paneli) — özet, yaklaşan işler, takvim, süresi
/// yaklaşanlar, proje ve hizmet dağılımı, son işlemler, yapılacaklar.
struct DashboardView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}

    @State private var term = ConstructionTerm.all.randomElement()

    private var isWide: Bool { sizeClass != .compact }

    static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    TrialBanner()
                    OnboardingCard()
                    if let term { TermCard(term: term) }
                    StatGrid(columns: isWide ? 4 : 2)
                    if isWide {
                        HStack(alignment: .top, spacing: 16) {
                            UpcomingCard()
                            CalendarCard()
                        }
                        HStack(alignment: .top, spacing: 16) {
                            StatusChartCard()
                            ServiceChartCard()
                        }
                        HStack(alignment: .top, spacing: 16) {
                            ExpiringCard()
                            TodoCard()
                        }
                    } else {
                        UpcomingCard()
                        CalendarCard()
                        ExpiringCard()
                        TodoCard()
                        StatusChartCard()
                        ServiceChartCard()
                        if Self.isPhone { CalculatorLinksCard() }
                    }
                    ActivityCard()
                }
                .padding(16)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
            .background(AppBackground())
            .navigationTitle("Ana Sayfa")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup {
                    NotificationsButton(action: onShowNotifications)
                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
            .navigationDestination(for: ProjectRoute.self) { route in
                if let project = store.project(id: route.id) {
                    ProjectDetailView(project: project)
                } else {
                    ContentUnavailableView("Proje bulunamadı", systemImage: "folder")
                }
            }
            .navigationDestination(for: ContactRoute.self) { route in
                ContactRouteView(id: route.id)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Self.greeting()) — projelerinizi yönetin ve takip edin")
                .font(.brand(.subheadline, weight: .medium))
                .foregroundStyle(Brand.muted)
            Text("Proje Paneli.")
                .font(.brand(.largeTitle, weight: .heavy))
                .foregroundStyle(Brand.ink)
        }
    }

    static func greeting() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Günaydın"
        case 12..<18: return "İyi günler"
        default: return "İyi akşamlar"
        }
    }
}

struct ProjectRoute: Hashable { let id: String }
struct ContactRoute: Hashable { let id: String }

// MARK: - Kart iskeleti

private struct CardHead: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = Brand.orange

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.brand(.headline, weight: .bold)).foregroundStyle(Brand.ink)
                Text(subtitle).font(.brand(.caption)).foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct TermCard: View {
    let term: ConstructionTerm

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("TERİM")
                .font(.brand(.caption2, weight: .bold))
                .foregroundStyle(Brand.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Brand.orange.opacity(0.15), in: Capsule())
            Text("\(Text(term.term).bold()) — \(term.def)")
                .font(.brand(.subheadline))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 20, padding: 12)
    }
}

// MARK: - Özet göstergeler

private struct StatGrid: View {
    @Environment(OfficeStore.self) private var store
    let columns: Int

    var body: some View {
        let active = store.projects.filter { $0.status == .ongoing }.count
        let upcoming = store.datedItems.filter { $0.kind == .serviceTarget }.count
        let documents = store.projects.reduce(0) { $0 + $1.documents.count }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            StatCard(label: "Toplam Proje", value: store.projects.count, hint: "\(active) devam ediyor", systemImage: "folder.fill", tint: Brand.orange)
            StatCard(label: "Yaklaşan İş", value: upcoming, hint: "Hedef tarihi girilmiş", systemImage: "checkmark.circle.fill", tint: Brand.violet)
            StatCard(label: "Kayıtlı Evrak", value: documents, hint: "\(store.projects.count) projede", systemImage: "doc.fill", tint: Brand.blue)
            StatCard(label: "Kişi", value: store.contacts.count, hint: "Müşteri, arsa sahibi, müteahhit", systemImage: "person.2.fill", tint: Brand.emerald)
        }
    }
}

private struct StatCard: View {
    let label: String
    let value: Int
    let hint: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text("\(value)")
                .font(.brand(.title, weight: .heavy).monospacedDigit())
                .foregroundStyle(Brand.ink)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.brand(.subheadline, weight: .semibold)).foregroundStyle(Brand.ink)
                Text(hint).font(.brand(.caption)).foregroundStyle(Brand.muted).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, padding: 14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Yaklaşan işler

private struct UpcomingCard: View {
    @Environment(OfficeStore.self) private var store

    var body: some View {
        let items = Array(store.datedItems.filter { $0.kind == .serviceTarget }.prefix(5))
        VStack(alignment: .leading, spacing: 12) {
            CardHead(title: "Yaklaşan İşler", subtitle: "Hedef tarihi en yakın hizmetler", systemImage: "checkmark.circle")
            if items.isEmpty {
                Text("Hedef tarihi girilmiş devam eden hizmet yok.")
                    .font(.brand(.callout)).foregroundStyle(Brand.muted)
            }
            ForEach(items) { item in
                NavigationLink(value: ProjectRoute(id: item.projectId ?? "")) {
                    DatedRow(item: item)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private struct DatedRow: View {
    let item: DatedItem

    var body: some View {
        let days = DateText.daysUntil(item.dayKey)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.brand(.subheadline, weight: .semibold)).foregroundStyle(Brand.ink).lineLimit(1)
                Text(item.subtitle).font(.brand(.caption)).foregroundStyle(Brand.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(DateText.day(item.dayKey) ?? item.dayKey)
                    .font(.brand(.caption, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                if let days {
                    Text(Self.dayText(days))
                        .font(.brand(.caption2, weight: .semibold))
                        .foregroundStyle(days < 0 ? Brand.red : days <= 7 ? Brand.amber : Brand.muted)
                }
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Brand.muted)
        }
        .contentShape(Rectangle())
    }

    static func dayText(_ days: Int) -> String {
        switch days {
        case ..<0: return "\(-days) gün geçti"
        case 0: return "Bugün"
        case 1: return "Yarın"
        default: return "\(days) gün kaldı"
        }
    }
}

// MARK: - Takvim

private struct CalendarCard: View {
    @Environment(OfficeStore.self) private var store
    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!
    @State private var selected: String?

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "tr_TR")
        c.firstWeekday = 2
        return c
    }

    var body: some View {
        let byDay = Dictionary(grouping: store.datedItems, by: \.dayKey)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardHead(title: monthTitle, subtitle: "Hedef tarihler ve süre bitişleri", systemImage: "calendar", tint: Brand.blue)
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).accessibilityLabel("Önceki ay")
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).accessibilityLabel("Sonraki ay")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(["Pzt", "Sal", "Çar", "Per", "Cum", "Cmt", "Paz"], id: \.self) { name in
                    Text(name).font(.brand(.caption2, weight: .semibold)).foregroundStyle(Brand.muted)
                }
                ForEach(Array(gridDays.enumerated()), id: \.offset) { _, day in
                    if let day {
                        let key = DateText.key(day)
                        let count = byDay[key]?.count ?? 0
                        let isToday = calendar.isDateInToday(day)
                        Button {
                            selected = selected == key ? nil : key
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(calendar.component(.day, from: day))")
                                    .font(.brand(.footnote, weight: isToday ? .bold : .regular))
                                    .foregroundStyle(selected == key ? Color.white : isToday ? Brand.orange : Brand.ink)
                                Circle()
                                    .fill(count > 0 ? (selected == key ? Color.white : Brand.orange) : Color.clear)
                                    .frame(width: 5, height: 5)
                            }
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(selected == key ? Brand.orange : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(DateText.day(key) ?? key), \(count) iş")
                    } else {
                        Color.clear.frame(height: 34)
                    }
                }
            }
            if let selected {
                let items = byDay[selected] ?? []
                if items.isEmpty {
                    Text("\(DateText.day(selected) ?? selected): kayıtlı iş yok.")
                        .font(.brand(.caption)).foregroundStyle(Brand.muted)
                }
                ForEach(items) { item in
                    DatedLink(item: item)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var monthTitle: String {
        month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "tr_TR"))).capitalized(with: Locale(identifier: "tr_TR"))
    }

    private var gridDays: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: month)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            days.append(calendar.date(byAdding: .day, value: day - 1, to: month))
        }
        return days
    }

    private func shift(_ value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: month) {
            month = next
            selected = nil
        }
    }
}

private struct DatedLink: View {
    let item: DatedItem

    var body: some View {
        if let projectId = item.projectId {
            NavigationLink(value: ProjectRoute(id: projectId)) { DatedRow(item: item) }
                .buttonStyle(.plain)
        } else if let contactId = item.contactId {
            NavigationLink(value: ContactRoute(id: contactId)) { DatedRow(item: item) }
                .buttonStyle(.plain)
        }
    }
}

// MARK: - Süresi yaklaşanlar

private struct ExpiringCard: View {
    @Environment(OfficeStore.self) private var store

    var body: some View {
        let items = store.datedItems.filter {
            $0.kind != .serviceTarget && (DateText.daysUntil($0.dayKey) ?? 999) <= 60
        }
        VStack(alignment: .leading, spacing: 12) {
            CardHead(title: "Süresi Yaklaşanlar", subtitle: "60 gün içinde biten evrak ve vekaletnameler", systemImage: "hourglass", tint: Brand.amber)
            if items.isEmpty {
                Text("Yakın zamanda süresi dolan evrak ya da vekaletname yok.")
                    .font(.brand(.callout)).foregroundStyle(Brand.muted)
            }
            ForEach(items.prefix(6)) { item in
                DatedLink(item: item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - Grafikler

private struct StatusChartCard: View {
    @Environment(OfficeStore.self) private var store

    var body: some View {
        let rows: [(String, Int, Color)] = ProjectStatus.allCases.map { status in
            (status.label, store.projects.filter { $0.status == status }.count, status.color)
        }
        let total = rows.reduce(0) { $0 + $1.1 }
        VStack(alignment: .leading, spacing: 12) {
            CardHead(title: "Projeler Özeti", subtitle: "Duruma göre dağılım", systemImage: "chart.pie", tint: Brand.orange)
            HStack(spacing: 16) {
                Chart(rows, id: \.0) { row in
                    SectorMark(angle: .value("Proje", row.1), innerRadius: .ratio(0.62), angularInset: 2)
                        .foregroundStyle(row.2)
                }
                .frame(width: 110, height: 110)
                .overlay {
                    VStack(spacing: 0) {
                        Text("\(total)").font(.brand(.title2, weight: .heavy)).foregroundStyle(Brand.ink)
                        Text("proje").font(.brand(.caption2)).foregroundStyle(Brand.muted)
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows, id: \.0) { row in
                        HStack(spacing: 8) {
                            Circle().fill(row.2).frame(width: 8, height: 8)
                            Text(row.0).font(.brand(.subheadline)).foregroundStyle(Brand.ink)
                            Spacer()
                            Text("\(row.1)").font(.brand(.subheadline, weight: .semibold).monospacedDigit()).foregroundStyle(Brand.ink)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private struct ServiceChartCard: View {
    @Environment(OfficeStore.self) private var store

    var body: some View {
        let rows = store.serviceTypes.values
            .map { type in (type.name, store.projects.reduce(0) { $0 + $1.services.filter { $0.serviceTypeId == type.id }.count }) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
        VStack(alignment: .leading, spacing: 12) {
            CardHead(title: "Hizmet Dağılımı", subtitle: "Projelerdeki hizmet türleri", systemImage: "chart.bar", tint: Brand.violet)
            if rows.isEmpty {
                Text("Henüz hizmet eklenmemiş.").font(.brand(.callout)).foregroundStyle(Brand.muted)
            } else {
                // Hizmet adı çubuğun üstünde: uzun adlar çubukla çakışmaz.
                let maxCount = rows.map(\.1).max() ?? 1
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows, id: \.0) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.0)
                                    .font(.brand(.caption))
                                    .foregroundStyle(Brand.ink)
                                    .lineLimit(2)
                                Spacer(minLength: 8)
                                Text("\(row.1)")
                                    .font(.brand(.caption, weight: .semibold))
                                    .foregroundStyle(Brand.ink)
                                    .monospacedDigit()
                            }
                            GeometryReader { proxy in
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Brand.orange.gradient)
                                    .frame(width: max(8, proxy.size.width * CGFloat(row.1) / CGFloat(maxCount)))
                            }
                            .frame(height: 12)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - Son işlemler

private struct ActivityCard: View {
    @Environment(OfficeStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHead(title: "Son İşlemler", subtitle: "Ekibin son hareketleri", systemImage: "clock.arrow.circlepath", tint: Brand.blue)
            if store.activity.isEmpty {
                Text("Henüz hareket yok.").font(.brand(.callout)).foregroundStyle(Brand.muted)
            }
            ForEach(store.activity.prefix(8)) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text).font(.brand(.subheadline)).foregroundStyle(Brand.ink)
                    Text([item.projectName, item.byName, DateText.dayTime(item.at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.brand(.caption)).foregroundStyle(Brand.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - Yapılacaklar

private struct TodoCard: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    @State private var text = ""
    @State private var editing: TodoItem?
    @State private var editText = ""
    @State private var errorMessage: String?
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHead(title: "Yapılacak İşler", subtitle: "Size özel not defteri", systemImage: "checklist", tint: Brand.emerald)
            HStack {
                TextField("Yeni iş ekle", text: $text)
                    .textFieldStyle(.brand)
                    .focused($inputFocused)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Brand.orange)
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Ekle")
            }
            if let errorMessage {
                Text(errorMessage).font(.brand(.caption)).foregroundStyle(Brand.red)
            }
            ForEach(store.todos.sorted { !$0.done && $1.done }) { todo in
                HStack(spacing: 10) {
                    Button {
                        perform { try await store.setTodo(todo, done: !todo.done) }
                    } label: {
                        Image(systemName: todo.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(todo.done ? Brand.emerald : Brand.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(todo.done ? "Tamamlanmadı olarak işaretle" : "Tamamlandı olarak işaretle")
                    Text(todo.text)
                        .font(.brand(.subheadline))
                        .foregroundStyle(todo.done ? Brand.muted : Brand.ink)
                        .strikethrough(todo.done)
                    Spacer()
                    Menu {
                        Button("Düzenle", systemImage: "pencil") { editText = todo.text; editing = todo }
                        Button("Sil", systemImage: "trash", role: .destructive) {
                            perform { try await store.deleteTodo(todo) }
                        }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(Brand.muted).frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .alert("İşi düzenle", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("İş", text: $editText)
            Button("Vazgeç", role: .cancel) { editing = nil }
            Button("Kaydet") {
                if let todo = editing {
                    let value = editText
                    perform { try await store.updateTodo(todo, text: value) }
                }
                editing = nil
            }
        }
    }

    private func add() {
        let value = text
        // Ekledikten sonra klavye kapanır (boş metinle Bitti'ye basılsa da).
        inputFocused = false
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty,
              let uid = session.member?.uid else { return }
        text = ""
        perform { try await store.addTodo(value, uid: uid) }
    }

    private func perform(_ operation: @escaping () async throws -> Void) {
        Task {
            do {
                try await operation()
                errorMessage = nil
            } catch {
                errorMessage = "İşlem yapılamadı: \(error.localizedDescription)"
            }
        }
    }
}


/// Kişi ayrıntısı + düzenleme sayfası (ana sayfa ve aramadan açılır).
struct ContactRouteView: View {
    @Environment(OfficeStore.self) private var store
    let id: String
    @State private var editing = false

    var body: some View {
        if let contact = store.contact(id: id) {
            ContactDetailView(contact: contact, onEdit: { editing = true })
                .sheet(isPresented: $editing) {
                    ContactFormView(contact: contact) { _ in }
                }
        } else {
            ContentUnavailableView("Kişi bulunamadı", systemImage: "person")
        }
    }
}
