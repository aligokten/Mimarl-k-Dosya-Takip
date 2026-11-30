import Foundation
import CryptoKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Push bildirim kaydı: izin ister, APNs → FCM token'ını alır ve
/// userDevices/{uid}/tokens/{sha256(token)} altına yazar. Gönderimi
/// pushOnNotification Cloud Function'ı yapar.
///
/// Not: Bildirimin cihaza ulaşması için Firebase'e APNs anahtarı yüklenmiş ve
/// uygulama "Push Notifications" yetkisiyle imzalanmış olmalı (Apple
/// Developer Program). Bu yoksa kayıt sessizce atlanır.
@MainActor
final class PushManager: NSObject {
    static let shared = PushManager()
    var pendingChat = false

    private var uid: String?
    private var token: String?

    func configure() {
        Messaging.messaging().delegate = self
        UNUserNotificationCenter.current().delegate = self
    }

    /// Oturum açıldığında: izin iste, uzak bildirimlere kaydol, token'ı yaz.
    func enable(for uid: String) async {
        self.uid = uid
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        guard granted else { return }
        #if canImport(UIKit)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif canImport(AppKit)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
        if let token = try? await Messaging.messaging().token() {
            await save(token)
        }
    }

    /// Oturum kapanmadan önce: bu cihazın kaydını sil (aksi halde eski
    /// kullanıcının bildirimleri bu cihaza gelmeye devam eder).
    func disable() async {
        defer { uid = nil }
        guard let uid, let token else { return }
        try? await Self.tokenRef(uid: uid, token: token).delete()
        try? await Messaging.messaging().deleteToken()
        self.token = nil
    }

    /// Uygulama simgesindeki rozet = okunmamış bildirim sayısı.
    func setBadge(_ count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
    }

    fileprivate func save(_ token: String) async {
        self.token = token
        guard let uid, Auth.auth().currentUser?.uid == uid else { return }
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "macos"
        #endif
        try? await Self.tokenRef(uid: uid, token: token).setData([
            "token": token,
            "platform": platform,
            "updatedAt": ISO8601DateFormatter.webStyle.string(from: Date()),
        ])
    }

    private static func tokenRef(uid: String, token: String) -> DocumentReference {
        let id = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        return Firestore.firestore()
            .collection("userDevices").document(uid)
            .collection("tokens").document(id)
    }
}

extension PushManager: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken else { return }
        Task { @MainActor in
            await PushManager.shared.save(fcmToken)
        }
    }
}

extension PushManager: UNUserNotificationCenterDelegate {
    /// Uygulama açıkken gelen bildirim de banner olarak gösterilir.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Bildirime dokunulunca: sohbet bildirimiyse Sohbet sekmesine geçilir.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard (info["kind"] as? String) == "SOHBET", info["chatMessageId"] != nil else { return }
        await MainActor.run {
            PushManager.shared.pendingChat = true
            NotificationCenter.default.post(name: PushManager.openChat, object: nil)
        }
    }
}

extension PushManager {
    static let openChat = Notification.Name("ruhsat360.openChat")

    /// Uygulama bildirimle soğuk açıldıysa ana ekran ilk görünüşte bakar.
    func consumePendingChat() -> Bool {
        defer { pendingChat = false }
        return pendingChat
    }
}

// MARK: - APNs token'ını Firebase Messaging'e iletme

#if canImport(UIKit)
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }
}
#elseif canImport(AppKit)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }
}
#endif
