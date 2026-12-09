import Foundation
import Observation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import GoogleSignIn
import AuthenticationServices
import CryptoKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Oturum, ofis ve üyelik durumunu yönetir. Web panelindeki initAuth /
/// signInWithEmail akışlarının native karşılığıdır ve aynı Firestore
/// kurallarına tabidir.
@MainActor
@Observable
final class SessionStore {
    enum Phase: Equatable {
        case loading
        case signedOut
        case noOffice(email: String)
        case inactive(officeName: String)
        case failed(String)
        case ready
    }

    private(set) var phase: Phase = .loading
    private(set) var office: Office?
    private(set) var member: Member?

    /// Ofis yöneticisi mi? (rol ADMIN ya da ofis sahibi; sunucu ayrıca denetler)
    var isAdmin: Bool {
        guard let member else { return false }
        return member.role == "ADMIN" || office?.ownerUid == member.uid
    }
    /// Hesaba bağlı giriş sağlayıcıları ("password", "google.com", "apple.com").
    private(set) var linkedProviders: Set<String> = []

    /// Ofisin anlık verileri (projeler, hizmet türleri, kişiler).
    let officeData = OfficeStore()

    /// Cloud Functions bölgesi (functions/index.js ile aynı).
    private let functionsRegion = "europe-west1"

    /// E-posta/şifreyle ilk girişte davet sunucuda kabul edilirken oturum
    /// dinleyicisi üyelik aramaz; kabul bitince yükleme buradan yapılır.
    private var acceptingInvite = false

    @ObservationIgnored private var authHandle: AuthStateDidChangeListenerHandle?

    init() {
        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                await self?.authChanged(user)
            }
        }
    }

    // MARK: - Oturum durumu

    private func authChanged(_ user: User?) async {
        refreshProviders()
        guard let user else {
            officeData.stop()
            office = nil
            member = nil
            phase = .signedOut
            return
        }
        if acceptingInvite { return }
        await loadOffice(for: user)
    }

    func reload() async {
        guard let user = Auth.auth().currentUser else {
            phase = .signedOut
            return
        }
        await loadOffice(for: user)
    }

    /// userOfficeIndex → offices/{id} → offices/{id}/members/{uid}
    private func loadOffice(for user: User) async {
        phase = .loading
        let db = Firestore.firestore()
        do {
            let index = try await db.collection("userOfficeIndex").document(user.uid).getDocument()
            guard let officeId = index.data()?["primaryOfficeId"] as? String, !officeId.isEmpty else {
                phase = .noOffice(email: user.email ?? "")
                return
            }

            let officeRef = db.collection("offices").document(officeId)
            async let officeSnap = officeRef.getDocument()
            async let memberSnap = officeRef.collection("members").document(user.uid).getDocument()
            let (officeDoc, memberDoc) = try await (officeSnap, memberSnap)

            guard let officeData = officeDoc.data(), let memberData = memberDoc.data() else {
                phase = .noOffice(email: user.email ?? "")
                return
            }

            let office = Office(id: officeId, data: officeData)
            self.office = office
            let member = Member(uid: user.uid, data: memberData)
            self.member = member
            if office.isActive {
                let admin = member.role == "ADMIN" || office.ownerUid == user.uid
                self.officeData.start(officeId: officeId, uid: user.uid, isAdmin: admin, officeName: office.name)
                phase = .ready
                Task { await PushManager.shared.enable(for: user.uid) }
            } else {
                self.officeData.stop()
                phase = .inactive(officeName: office.name)
            }
        } catch {
            // Erişim reddi (ör. ofis aktif değilken üyelik okuması) ya da ağ hatası.
            phase = .failed("Ofis bilgileri yüklenemedi. İnternet bağlantınızı kontrol edip tekrar deneyin.\n(\(error.localizedDescription))")
        }
    }

    // MARK: - Giriş

    /// Çalışan girişi. Hesap yoksa (ilk giriş) geçici şifreyle hesap açılır ve
    /// davet sunucuda acceptPasswordInvite ile doğrulanır.
    func signIn(email rawEmail: String, password: String) async throws {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty, !password.isEmpty else {
            throw SignInError("E-posta ve şifre gerekli.")
        }

        do {
            try await Auth.auth().signIn(withEmail: email, password: password)
            return
        } catch {
            // Hesap yok (ilk giriş) ya da şifre yanlış: ayırt etmek için hesap açmayı deneriz.
        }

        acceptingInvite = true
        defer { acceptingInvite = false }

        let result: AuthDataResult
        do {
            result = try await Auth.auth().createUser(withEmail: email, password: password)
        } catch {
            let code = (error as NSError).code
            switch code {
            case AuthErrorCode.emailAlreadyInUse.rawValue:
                throw SignInError("E-posta veya şifre hatalı.")
            case AuthErrorCode.weakPassword.rawValue:
                throw SignInError("Şifre en az 6 karakter olmalı.")
            case AuthErrorCode.invalidEmail.rawValue:
                throw SignInError("Geçersiz e-posta adresi.")
            default:
                throw SignInError("Giriş yapılamadı. Bilgileri kontrol edin.")
            }
        }

        do {
            let accept = Functions.functions(region: functionsRegion).httpsCallable("acceptPasswordInvite")
            _ = try await accept.call(["password": password])
        } catch {
            try? await result.user.delete()
            let nsError = error as NSError
            if nsError.domain == FunctionsErrorDomain,
               let code = FunctionsErrorCode(rawValue: nsError.code),
               [.notFound, .permissionDenied, .resourceExhausted, .failedPrecondition].contains(code) {
                throw SignInError(nsError.localizedDescription)
            }
            throw SignInError("Üyelik oluşturulamadı, tekrar deneyin.")
        }

        acceptingInvite = false
        await loadOffice(for: result.user)
    }

    // MARK: - Kayıt (yeni ofis, 7 gün deneme)

    /// E-posta ile yeni hesap; doğrulama e-postası gönderilir. Ofis, e-posta
    /// doğrulandıktan sonra createTrialOffice ile açılır.
    func signUp(email rawEmail: String, password: String) async throws {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty, !password.isEmpty else { throw SignInError("E-posta ve şifre gerekli.") }
        do {
            let result = try await Auth.auth().createUser(withEmail: email, password: password)
            try? await result.user.sendEmailVerification()
        } catch {
            switch (error as NSError).code {
            case AuthErrorCode.emailAlreadyInUse.rawValue:
                throw SignInError("Bu e-posta ile hesap var. Giriş Yap'ı kullanın.")
            case AuthErrorCode.weakPassword.rawValue:
                throw SignInError("Şifre en az 6 karakter olmalı.")
            case AuthErrorCode.invalidEmail.rawValue:
                throw SignInError("Geçersiz e-posta adresi.")
            default:
                throw SignInError("Hesap oluşturulamadı: \(error.localizedDescription)")
            }
        }
    }

    /// Apple/Google hesapları doğrulanmış sayılır; e-posta/şifrede bağlantıya tıklanmalı.
    var emailVerified: Bool {
        guard let user = Auth.auth().currentUser else { return false }
        return user.isEmailVerified || user.providerData.contains { $0.providerID != "password" }
    }

    func resendVerificationEmail() async throws {
        guard let user = Auth.auth().currentUser else { return }
        try await user.sendEmailVerification()
    }

    /// Doğrulama bağlantısına tıklandıysa kullanıcıyı ve kimlik belirtecini yeniler.
    func refreshEmailVerification() async -> Bool {
        guard let user = Auth.auth().currentUser else { return false }
        try? await user.reload()
        if Auth.auth().currentUser?.isEmailVerified == true {
            _ = try? await Auth.auth().currentUser?.getIDTokenResult(forcingRefresh: true)
            return true
        }
        return emailVerified
    }

    func createTrialOffice(officeName: String, displayName: String, phone: String) async throws {
        _ = try? await Auth.auth().currentUser?.getIDTokenResult(forcingRefresh: true)
        do {
            _ = try await Functions.functions(region: functionsRegion).httpsCallable("createTrialOffice").call([
                "officeName": officeName,
                "displayName": displayName,
                "phone": phone,
            ])
        } catch {
            let nsError = error as NSError
            if nsError.domain == FunctionsErrorDomain {
                throw SignInError(nsError.localizedDescription)
            }
            throw SignInError("Ofis oluşturulamadı, tekrar deneyin.")
        }
        await reload()
    }

    /// Ofis yöneticisi girişi (Google).
    func signInWithGoogle() async throws {
        guard let presenter = Self.presentationAnchor() else {
            throw SignInError("Giriş penceresi açılamadı.")
        }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let idToken = result.user.idToken?.tokenString else {
            throw SignInError("Google girişi tamamlanamadı.")
        }
        let credential = GoogleAuthProvider.credential(
            withIDToken: idToken,
            accessToken: result.user.accessToken.tokenString
        )
        try await Auth.auth().signIn(with: credential)
    }

    func signOut() {
        Task {
            // Cihaz kaydı, oturum hâlâ açıkken silinmeli (kurallar gereği).
            await PushManager.shared.disable()
            officeData.stop()
            GIDSignIn.sharedInstance.signOut()
            try? Auth.auth().signOut()
        }
    }

    // MARK: - Şifre değiştirme

    /// İlk girişte geçici şifreyi değiştirir ve üyelik kaydındaki bayrağı kapatır.
    func changePassword(to newPassword: String) async throws {
        guard let user = Auth.auth().currentUser, let office, var member else {
            throw SignInError("Oturum bulunamadı.")
        }
        do {
            try await user.updatePassword(to: newPassword)
        } catch {
            if (error as NSError).code == AuthErrorCode.requiresRecentLogin.rawValue {
                throw SignInError("Güvenlik için çıkış yapıp tekrar giriş yapın, sonra şifreyi değiştirin.")
            }
            throw SignInError("Şifre değiştirilemedi: \(error.localizedDescription)")
        }
        try await Firestore.firestore()
            .collection("offices").document(office.id)
            .collection("members").document(user.uid)
            .updateData(["mustChangePassword": false])
        member.mustChangePassword = false
        self.member = member
    }

    // MARK: - Profil

    /// Ad, telefon ve unvanı günceller (kurallar üyenin yalnızca bu alanları
    /// değiştirmesine izin verir).
    func updateProfile(displayName: String, phone: String, title: String) async throws {
        guard let member, let officeId = office?.id else { throw SignInError("Oturum bulunamadı.") }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SignInError("Ad boş olamaz.") }
        func value(_ text: String) -> Any {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? FieldValue.delete() : trimmed
        }
        let ref = Firestore.firestore().collection("offices").document(officeId).collection("members").document(member.uid)
        do {
            try await ref.updateData(["displayName": name, "phone": value(phone), "title": value(title)])
            let snapshot = try await ref.getDocument()
            if let data = snapshot.data() { self.member = Member(uid: member.uid, data: data) }
        } catch {
            throw SignInError("Profil kaydedilemedi: \(error.localizedDescription)")
        }
    }

    // MARK: - Apple ile Giriş

    enum AppleMode {
        case signIn
        /// Oturumdaki hesaba Apple hesabını bağla.
        case link
        /// Hassas işlem öncesi kimliği yeniden doğrula.
        case reauthenticate
    }

    /// Kullanıcı Apple penceresini kapattı; hata gösterilmez.
    struct AppleCancelled: Error {}

    /// Gönderilen isteklerin nonce'ları (SHA256 özeti → ham değer). Düğme
    /// isteği birden fazla kez hazırlayabildiği için tek bir değişken yerine
    /// kimlik belirtecindeki özetle eşleştirilir.
    @ObservationIgnored private var appleNonces: [String: String] = [:]

    var isAppleLinked: Bool { linkedProviders.contains("apple.com") }

    private func refreshProviders() {
        linkedProviders = Set(Auth.auth().currentUser?.providerData.map(\.providerID) ?? [])
    }

    /// SignInWithAppleButton isteğini hazırlar (tek kullanımlık nonce ile).
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonce()
        let hashed = Self.sha256(nonce)
        if appleNonces.count > 8 { appleNonces.removeAll() }
        appleNonces[hashed] = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = hashed
    }

    /// Apple penceresinin sonucunu Firebase'e iletir. Apple yetkilendirme
    /// kodunu döndürür (hesap silinirken Apple erişimini iptal etmek için).
    @discardableResult
    func completeApple(_ result: Result<ASAuthorization, Error>, mode: AppleMode) async throws -> String? {
        let authorization: ASAuthorization
        switch result {
        case .success(let value):
            authorization = value
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { throw AppleCancelled() }
            throw SignInError("Apple ile giriş tamamlanamadı: \(error.localizedDescription)")
        }
        guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = apple.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8),
              let hashed = Self.jwtClaim("nonce", in: idToken),
              let nonce = appleNonces[hashed] else {
            throw SignInError("Apple kimlik bilgisi alınamadı. Tekrar deneyin.")
        }
        appleNonces.removeAll()
        let credential = OAuthProvider.appleCredential(withIDToken: idToken, rawNonce: nonce, fullName: apple.fullName)
        let code = apple.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }

        do {
            switch mode {
            case .signIn:
                let result = try await Auth.auth().signIn(with: credential)
                await saveAppleName(apple.fullName, for: result.user)
            case .link:
                guard let user = Auth.auth().currentUser else { throw SignInError("Oturum bulunamadı.") }
                let result = try await user.link(with: credential)
                await saveAppleName(apple.fullName, for: result.user)
            case .reauthenticate:
                guard let user = Auth.auth().currentUser else { throw SignInError("Oturum bulunamadı.") }
                try await user.reauthenticate(with: credential)
                _ = try await user.getIDTokenResult(forcingRefresh: true)
            }
        } catch let error as SignInError {
            throw error
        } catch {
            let code = (error as NSError).code
            switch code {
            case AuthErrorCode.accountExistsWithDifferentCredential.rawValue,
                 AuthErrorCode.emailAlreadyInUse.rawValue:
                throw SignInError("Bu e-posta adresiyle zaten bir Ruhsat360 hesabınız var. Önce Google veya şifrenizle giriş yapın, ardından Hesap sayfasından \"Apple hesabını bağla\"yı kullanın.")
            case AuthErrorCode.credentialAlreadyInUse.rawValue:
                throw SignInError("Bu Apple hesabı başka bir Ruhsat360 hesabına bağlı.")
            case AuthErrorCode.providerAlreadyLinked.rawValue:
                break
            case AuthErrorCode.userMismatch.rawValue:
                throw SignInError("Hesabınıza bağlı Apple hesabıyla doğrulama yapın.")
            default:
                throw SignInError("Apple ile işlem tamamlanamadı: \(error.localizedDescription)")
            }
        }
        refreshProviders()
        return code
    }

    /// Apple yalnızca ilk girişte ad bilgisi verir; hesapta ad yoksa kaydedilir.
    private func saveAppleName(_ name: PersonNameComponents?, for user: User) async {
        guard user.displayName?.isEmpty ?? true, let name else { return }
        let formatted = PersonNameComponentsFormatter.localizedString(from: name, style: .default)
        guard !formatted.isEmpty else { return }
        let change = user.createProfileChangeRequest()
        change.displayName = formatted
        try? await change.commitChanges()
    }

    /// Hesap silinirken Apple'daki uygulama erişimini iptal eder (Apple şartı).
    func revokeApple(authorizationCode: String) async {
        do {
            try await Auth.auth().revokeToken(withAuthorizationCode: authorizationCode)
        } catch {
            // İptal başarısız olsa da hesap silme sürer; kullanıcı Apple
            // Kimliği ayarlarından erişimi elle kaldırabilir.
            print("Apple erişimi iptal edilemedi: \(error.localizedDescription)")
        }
    }

    private static func randomNonce(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        precondition(status == errSecSuccess, "Güvenli rastgele sayı üretilemedi")
        return String(bytes.map { charset[Int($0) % charset.count] })
    }

    /// JWT gövdesinden bir alanı okur (imza doğrulaması Firebase'de yapılır).
    private static func jwtClaim(_ name: String, in token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json[name] as? String
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Hesap silme

    enum AccountDeletionResult {
        case deleted
        /// Ofisin başka yöneticisi yok; ofis de silinecek, ad yazılarak onaylanmalı.
        case needsOfficeConfirmation(officeName: String, memberCount: Int)
    }

    enum ReauthMethod { case apple, password, google }

    /// Yeniden doğrulamada kullanılacak yöntem. Apple bağlıysa Apple tercih
    /// edilir: hesap silinirken Apple erişimini iptal etmek için kod gerekir.
    var reauthMethod: ReauthMethod {
        if linkedProviders.contains("apple.com") { return .apple }
        if linkedProviders.contains("password") { return .password }
        return .google
    }

    /// Hesap e-posta/şifreyle mi açılmış (yeniden doğrulamada şifre sorulur)?
    var usesPasswordSignIn: Bool { reauthMethod == .password }

    var currentEmail: String? { Auth.auth().currentUser?.email }

    /// Hesap silme gibi hassas işlemlerden önce kimliği yeniden doğrular.
    func reauthenticate(password: String?) async throws {
        guard let user = Auth.auth().currentUser else { throw SignInError("Oturum bulunamadı.") }
        let credential: AuthCredential
        if usesPasswordSignIn {
            guard let password, !password.isEmpty, let email = user.email else {
                throw SignInError("Şifrenizi girin.")
            }
            credential = EmailAuthProvider.credential(withEmail: email, password: password)
        } else {
            guard let presenter = Self.presentationAnchor() else {
                throw SignInError("Giriş penceresi açılamadı.")
            }
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let idToken = result.user.idToken?.tokenString else {
                throw SignInError("Google doğrulaması tamamlanamadı.")
            }
            credential = GoogleAuthProvider.credential(
                withIDToken: idToken,
                accessToken: result.user.accessToken.tokenString
            )
        }
        do {
            try await user.reauthenticate(with: credential)
        } catch {
            let code = (error as NSError).code
            if code == AuthErrorCode.wrongPassword.rawValue || code == AuthErrorCode.invalidCredential.rawValue {
                throw SignInError("Şifre hatalı.")
            }
            if code == AuthErrorCode.userMismatch.rawValue {
                throw SignInError("Bu hesapla giriş yapmış olduğunuz Google hesabını seçin.")
            }
            throw SignInError("Kimlik doğrulanamadı: \(error.localizedDescription)")
        }
        // Sunucunun yeni giriş zamanını görmesi için kimlik belirteci yenilenir.
        _ = try await user.getIDTokenResult(forcingRefresh: true)
    }

    /// Hesabı sunucuda siler (deleteMyAccount). Ofis de silinecekse önce
    /// `needsOfficeConfirmation` döner; ofis adıyla tekrar çağrılmalıdır.
    func deleteAccount(confirmOfficeName: String? = nil) async throws -> AccountDeletionResult {
        var payload: [String: Any] = [:]
        if let confirmOfficeName {
            payload = ["deleteOffice": true, "confirmOfficeName": confirmOfficeName]
        }
        do {
            _ = try await Functions.functions(region: functionsRegion)
                .httpsCallable("deleteMyAccount")
                .call(payload)
        } catch {
            let nsError = error as NSError
            guard nsError.domain == FunctionsErrorDomain else {
                throw SignInError("Hesap silinemedi. İnternet bağlantınızı kontrol edip tekrar deneyin.")
            }
            let details = nsError.userInfo[FunctionsErrorDetailsKey] as? [String: Any]
            switch details?["reason"] as? String {
            case "OFFICE_DELETE_REQUIRED":
                return .needsOfficeConfirmation(
                    officeName: details?["officeName"] as? String ?? "",
                    memberCount: details?["memberCount"] as? Int ?? 0
                )
            case "REAUTH_REQUIRED":
                throw SignInError("Güvenlik için kimliğinizi yeniden doğrulayıp tekrar deneyin.")
            default:
                throw SignInError(nsError.localizedDescription)
            }
        }

        // Hesap sunucuda silindi; yerel oturumu ve cihaz kaydını temizle.
        await PushManager.shared.disable()
        officeData.stop()
        GIDSignIn.sharedInstance.signOut()
        try? Auth.auth().signOut()
        return .deleted
    }

    // MARK: - Yardımcılar

    #if canImport(UIKit)
    private static func presentationAnchor() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    #elseif canImport(AppKit)
    private static func presentationAnchor() -> NSWindow? {
        NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first
    }
    #endif
}

struct SignInError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
