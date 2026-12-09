import Foundation

/// Uygulamanın ana ekran widget'ı için yazdığı özet. Uygulama ve widget
/// uzantısı aynı App Group kapsayıcısını paylaşır; widget Firebase'e
/// bağlanmaz, yalnızca bu dosyayı okur.
struct WidgetSnapshot: Codable, Equatable {
    struct Notice: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var text: String
        var at: Date?
        var read: Bool
    }

    struct Due: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case serviceTarget, documentExpiry, poaExpiry }
        var id: String
        var kind: Kind
        var title: String
        var subtitle: String
        var projectId: String?
        /// Yerel gün (yyyy-MM-dd); kalan gün widget'ta o günün tarihine göre hesaplanır.
        var dayKey: String
    }

    var signedIn: Bool
    /// Bildirim uzantısı başka ofisin bildirimini işlemesin diye (eski özetlerde yok).
    var officeId: String?
    var officeName: String
    var updatedAt: Date
    var unreadCount: Int
    var notices: [Notice]
    var dues: [Due]
    var openTodoCount: Int
    var todos: [String]

    static let signedOut = WidgetSnapshot(
        signedIn: false, officeId: nil, officeName: "", updatedAt: Date(), unreadCount: 0,
        notices: [], dues: [], openTodoCount: 0, todos: []
    )

    /// Örnek veri (widget galerisi ve önizleme).
    static let sample = WidgetSnapshot(
        signedIn: true,
        officeId: nil,
        officeName: "SAGG+ Mimarlık",
        updatedAt: Date(),
        unreadCount: 3,
        notices: [
            Notice(id: "1", title: "Burgaz Konut", text: "Yapı ruhsatı aşaması tamamlandı", at: Date(), read: false),
            Notice(id: "2", title: "İzin", text: "Ayşe yıllık izin talebi gönderdi", at: Date().addingTimeInterval(-3600), read: false),
            Notice(id: "3", title: "Güllük Villa", text: "Projeye evrak eklendi", at: Date().addingTimeInterval(-7200), read: true),
        ],
        dues: [
            Due(id: "a", kind: .serviceTarget, title: "Burgaz Konut", subtitle: "Yapı Ruhsatı", projectId: nil, dayKey: WidgetDay.key(Date().addingTimeInterval(86_400))),
            Due(id: "b", kind: .documentExpiry, title: "İmar Durumu", subtitle: "Güllük Villa · evrak geçerliliği", projectId: nil, dayKey: WidgetDay.key(Date().addingTimeInterval(5 * 86_400))),
            Due(id: "c", kind: .poaExpiry, title: "Mehmet Yılmaz", subtitle: "Vekaletname bitişi", projectId: nil, dayKey: WidgetDay.key(Date().addingTimeInterval(20 * 86_400))),
        ],
        openTodoCount: 2,
        todos: ["Belediyeye dilekçe götür", "Statik hesapları kontrol et"]
    )
}

/// App Group'taki özet dosyası.
enum WidgetSnapshotStore {
    static let appGroup = "group.com.ruhsat360.app"
    static let widgetKind = "Ruhsat360Ozet"
    static let upcomingKind = "Ruhsat360Yaklasan"

    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widget-snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Kaydeder; içerik değişmediyse false döner (gereksiz widget yenilemesi olmasın).
    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let url = fileURL else { return false }
        if var previous = load() {
            previous.updatedAt = snapshot.updatedAt
            if previous == snapshot { return false }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return false }
        // Kilitli cihazda da widget okuyabilsin; içerik iş özetidir.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }
}

extension WidgetSnapshot {
    /// Push ile gelen bildirimi özete işler (uygulama kapalıyken). Okunmamış
    /// sayısı sunucunun gönderdiği kesin değerdir; liste en fazla 6 kayıt tutar.
    /// Özet değiştiyse true döner.
    mutating func applyPush(officeId: String, notificationId: String, title: String, text: String, unread: Int?) -> Bool {
        guard signedIn, self.officeId == nil || self.officeId == officeId else { return false }
        guard !notices.contains(where: { $0.id == notificationId }) else { return false }
        notices.insert(Notice(id: notificationId, title: title, text: text, at: Date(), read: false), at: 0)
        if notices.count > 6 { notices.removeLast(notices.count - 6) }
        unreadCount = unread ?? (unreadCount + 1)
        updatedAt = Date()
        return true
    }
}

/// "yyyy-MM-dd" yerel gün yardımcıları (uygulamadaki DateText ile aynı kural).
enum WidgetDay {
    static func key(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ key: String) -> Date? {
        let parts = key.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `reference` gününden hedef güne kalan gün (geçmişse negatif).
    static func daysLeft(_ key: String, from reference: Date) -> Int? {
        guard let target = date(key) else { return nil }
        let start = Calendar.current.startOfDay(for: reference)
        return Calendar.current.dateComponents([.day], from: start, to: target).day
    }

    static func label(_ days: Int) -> String {
        switch days {
        case ..<0: return "\(-days) gün geçti"
        case 0: return "Bugün"
        case 1: return "Yarın"
        default: return "\(days) gün"
        }
    }
}

/// Widget'tan uygulamaya derin bağlantılar.
enum WidgetLink {
    static let scheme = "ruhsat360"
    static let notifications = URL(string: "ruhsat360://bildirimler")!
    static let home = URL(string: "ruhsat360://ana-sayfa")!
    static func project(_ id: String) -> URL {
        URL(string: "ruhsat360://proje/\(id)")!
    }
}
