import UserNotifications
import WidgetKit

/// Bildirim servis uzantısı: her push (mutable-content) gösterilmeden önce
/// iOS bunu birkaç saniye çalıştırır — uygulama kapalı olsa bile. Gelen
/// bildirimi widget özetine işleyip widget'ları yeniler; bildirimin kendisi
/// değiştirilmeden gösterilir.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var content: UNNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        content = request.content

        let info = request.content.userInfo
        if let officeId = info["officeId"] as? String,
           let notificationId = info["notificationId"] as? String,
           var snapshot = WidgetSnapshotStore.load() {
            let title = (info["wTitle"] as? String) ?? request.content.title
            let text = (info["wText"] as? String) ?? request.content.body
            let unread = (info["unread"] as? String).flatMap(Int.init)
            if snapshot.applyPush(officeId: officeId, notificationId: notificationId, title: title, text: text, unread: unread),
               WidgetSnapshotStore.save(snapshot) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }

        contentHandler(request.content)
    }

    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let content {
            contentHandler(content)
        }
    }
}
