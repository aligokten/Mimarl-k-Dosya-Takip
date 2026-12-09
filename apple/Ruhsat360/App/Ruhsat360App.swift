import SwiftUI
import FirebaseCore
import GoogleSignIn

@main
struct Ruhsat360App: App {
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #elseif canImport(AppKit)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var session: SessionStore
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.dark.rawValue

    init() {
        RuhsatAppCheckFactory.install()
        FirebaseApp.configure()
        if let clientID = FirebaseApp.app()?.options.clientID {
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        }
        PushManager.shared.configure()
        _session = State(initialValue: SessionStore())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .dismissesKeyboardOnTapOutside()
                .tint(Brand.orange)
                .font(.brand(.body))
                .preferredColorScheme((AppearancePreference(rawValue: appearance) ?? .dark).colorScheme)
                .onOpenURL { url in
                    if DeepLinkRouter.shared.handle(url) { return }
                    _ = GIDSignIn.sharedInstance.handle(url)
                }
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 720)
        #endif
    }
}
