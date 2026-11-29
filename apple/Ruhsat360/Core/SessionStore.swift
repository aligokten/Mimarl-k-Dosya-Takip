import Foundation
import Observation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import GoogleSignIn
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
            self.member = Member(uid: user.uid, data: memberData)
            if office.isActive {
                self.officeData.start(officeId: officeId, uid: user.uid)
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
