import Foundation
import StoreKit
import FirebaseFunctions

/// App Store aboneliği (StoreKit 2). Satın alma ofis yöneticisi tarafından
/// yapılır ve ofisin tamamını kapsar. Her işlem Apple'ın imzasıyla
/// (jwsRepresentation) sunucuya gönderilir; erişimi sunucu açar
/// (verifyAppStorePurchase). Yenileme/iptal ayrıca sunucu bildirimleriyle gelir.
@MainActor
@Observable
final class SubscriptionStore {
    static let shared = SubscriptionStore()

    static let monthlyID = "com.ruhsat360.ofis.aylik"
    static let yearlyID = "com.ruhsat360.ofis.yillik"
    static let productIDs = [monthlyID, yearlyID]

    private(set) var appAccountToken: UUID?
    private(set) var lastError: String?
    private(set) var syncing = false

    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private weak var session: SessionStore?
    @ObservationIgnored private var syncedTransactionIDs: Set<UInt64> = []
    private let functions = Functions.functions(region: "europe-west1")

    private init() {}

    /// Uygulama açılışında bir kez: işlem güncellemelerini dinler.
    func start(session: SessionStore) {
        self.session = session
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(update)
            }
        }
    }

    /// Yönetici ofise girdiğinde/abonelik ekranı açıldığında: cihazdaki geçerli
    /// abonelik sunucuya bildirilir (ör. yenileme bildirimi gecikmişse).
    func syncCurrentEntitlements() async {
        guard canReport else { return }
        for await result in Transaction.currentEntitlements {
            await handle(result)
        }
    }

    func loadAppAccountToken(officeId: String) async {
        do {
            let result = try await functions.httpsCallable("appStoreAccountToken").call(["officeId": officeId])
            if let text = (result.data as? [String: Any])?["appAccountToken"] as? String {
                appAccountToken = UUID(uuidString: text)
            }
        } catch {
            lastError = "Satın alma hazırlanamadı: \(error.localizedDescription)"
        }
    }

    /// SubscriptionStoreView satın alma sonucu.
    func purchaseCompleted(_ result: Result<Product.PurchaseResult, Error>) async {
        switch result {
        case .success(.success(let verification)):
            await handle(verification)
        case .success(.pending):
            lastError = "Satın alma onay bekliyor (ör. Aile Paylaşımı onayı). Onaylanınca erişim açılır."
        case .success(.userCancelled):
            break
        case .success:
            break
        case .failure(let error):
            lastError = error.localizedDescription
        }
    }

    func restore() async {
        do {
            try await AppStore.sync()
            await syncCurrentEntitlements()
        } catch {
            lastError = "Satın almalar geri yüklenemedi: \(error.localizedDescription)"
        }
    }

    // MARK: - İç

    private var canReport: Bool {
        guard let session, session.office != nil else { return false }
        return session.isAdmin
    }

    private func handle(_ verification: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = verification,
              Self.productIDs.contains(transaction.productID) else { return }
        guard canReport, let session, let officeId = session.office?.id else {
            // Çalışan cihazında ya da oturum yokken: işlem bitirilir, erişimi
            // yöneticinin cihazı ve sunucu bildirimleri günceller.
            await transaction.finish()
            return
        }
        if syncedTransactionIDs.contains(transaction.id) { return }
        syncing = true
        defer { syncing = false }
        do {
            _ = try await functions.httpsCallable("verifyAppStorePurchase").call([
                "officeId": officeId,
                "signedTransaction": verification.jwsRepresentation,
            ])
            syncedTransactionIDs.insert(transaction.id)
            await transaction.finish()
            lastError = nil
            // Erişim yeni açıldıysa ya da denemeden aboneliğe geçildiyse ofis
            // bilgisi yeniden yüklenir (RootView ana ekrana geçer). Zaten
            // abone ve etkinse ekran yeniden yüklenmez.
            let office = session.office
            if office?.isActive != true || office?.isAppStore != true {
                await session.reload()
            }
        } catch {
            lastError = "Abonelik ofise bağlanamadı: \(error.localizedDescription)"
        }
    }
}
