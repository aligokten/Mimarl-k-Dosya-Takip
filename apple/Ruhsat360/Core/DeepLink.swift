import Foundation

/// Widget'tan gelen ruhsat360:// bağlantıları. Uygulama soğuk açıldığında
/// hedef ekran henüz yüklenmemiş olabilir; bekleyen hedef ekran göründüğünde
/// tüketilir (PushManager'daki sohbet yönlendirmesiyle aynı yöntem).
@MainActor
final class DeepLinkRouter {
    static let shared = DeepLinkRouter()
    static let route = Notification.Name("ruhsat360.deepLink")
    static let openProject = Notification.Name("ruhsat360.openProject")

    enum Target: Equatable {
        case home
        case notifications
        case project(String)
    }

    private(set) var pending: Target?
    private var pendingProjectId: String?

    /// ruhsat360:// bağlantısıysa işler ve true döner.
    func handle(_ url: URL) -> Bool {
        guard url.scheme == WidgetLink.scheme else { return false }
        let target: Target
        switch url.host() {
        case "bildirimler":
            target = .notifications
        case "proje":
            let id = url.pathComponents.dropFirst().first ?? ""
            // Firestore belge kimliği biçimi dışındaki değerler yok sayılır.
            guard !id.isEmpty, id.count <= 128, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                target = .home
                break
            }
            target = .project(id)
            pendingProjectId = id
        default:
            target = .home
        }
        pending = target
        NotificationCenter.default.post(name: Self.route, object: nil)
        return true
    }

    func consume() -> Target? {
        defer { pending = nil }
        return pending
    }

    /// Bekleyen proje; proje listesi henüz yüklenmediyse bekletilir.
    var pendingProject: String? { pendingProjectId }

    func clearProject() {
        pendingProjectId = nil
    }
}
