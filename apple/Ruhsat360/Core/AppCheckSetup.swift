import Foundation
import FirebaseCore
import FirebaseAppCheck
import DeviceCheck

/// App Check sağlayıcısı: Firebase'e isteklerin gerçek Ruhsat360
/// uygulamasından geldiğini kanıtlar. FirebaseApp.configure()'dan ÖNCE
/// kurulmalıdır.
///  - Hata ayıklama derlemesi: hata ayıklama sağlayıcısı (konsola yazılan
///    belirteç Firebase konsoluna eklenir).
///  - Yayın: App Attest; cihaz desteklemiyorsa DeviceCheck.
final class RuhsatAppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG
        return AppCheckDebugProvider(app: app)
        #else
        if DCAppAttestService.shared.isSupported, let provider = AppAttestProvider(app: app) {
            return provider
        }
        return DeviceCheckProvider(app: app)
        #endif
    }

    static func install() {
        AppCheck.setAppCheckProviderFactory(RuhsatAppCheckFactory())
    }
}
