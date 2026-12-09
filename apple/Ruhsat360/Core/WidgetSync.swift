import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Uygulamadan ana ekran widget'ına veri aktarımı (iOS). Mac'te widget
/// uzantısı yok; yazım App Group yoksa sessizce atlanır.
enum WidgetSync {
    @MainActor
    static func write(_ snapshot: WidgetSnapshot) {
        #if os(iOS)
        guard WidgetSnapshotStore.save(snapshot) else { return }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    @MainActor
    static func signOut() {
        write(.signedOut)
    }
}
