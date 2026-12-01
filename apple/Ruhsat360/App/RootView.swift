import SwiftUI

/// Oturum durumuna göre doğru ekranı gösterir.
struct RootView: View {
    @Environment(SessionStore.self) private var session

    var body: some View {
        Group {
            switch session.phase {
            case .loading:
                VStack(spacing: 18) {
                    BrandHeader()
                    ProgressView()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppBackground())
            case .signedOut:
                SignInView()
            case .noOffice(let email):
                CreateOfficeView(email: email)
            case .inactive(let officeName):
                if session.isAdmin {
                    // Deneme bitti ya da abonelik sona erdi: yönetici abone olur.
                    // Satın alma App Store üzerinden; başka ödeme yolu gösterilmez.
                    InactiveAdminView(officeName: officeName)
                } else {
                    StatusView(
                        title: "Ofis erişimi aktif değil",
                        message: "\(officeName) ofisinin Ruhsat360 erişimi şu an aktif değil. "
                            + "Devam etmek için ofis yöneticinizin aboneliği yenilemesi gerekiyor."
                    )
                }
            case .failed(let message):
                StatusView(title: "Bağlantı sorunu", message: message, showsRetry: true)
            case .ready:
                if session.member?.mustChangePassword == true {
                    ChangePasswordView()
                } else {
                    HomeView()
                }
            }
        }
        .animation(.default, value: session.phase)
        // Yönetici ofise girdiğinde cihazdaki geçerli abonelik sunucuyla eşitlenir.
        .task(id: session.phase) {
            SubscriptionStore.shared.start(session: session)
            switch session.phase {
            case .ready, .inactive:
                await SubscriptionStore.shared.syncCurrentEntitlements()
            default:
                break
            }
        }
    }
}

/// Bilgilendirme ekranı: oturumu kapatma (ve isteğe bağlı yeniden deneme) ile.
struct StatusView: View {
    @Environment(SessionStore.self) private var session
    let title: String
    let message: String
    var showsRetry = false
    /// Ofise bağlı olmayan hesap da uygulamadan silinebilmeli (App Store 5.1.1(v)).
    var showsDelete = false
    @State private var showDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BrandHeader()
                .padding(.bottom, 6)
            Text(title)
                .font(.brand(.title2, weight: .bold))
                .foregroundStyle(Brand.ink)
            Text(message)
                .font(.brand(.callout))
                .foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
            if showsRetry {
                Button("Tekrar Dene") { Task { await session.reload() } }
                    .buttonStyle(.brandPrimary)
            }
            Button("Çıkış Yap") { session.signOut() }
                .buttonStyle(.brandSecondary)
            if showsDelete {
                Button("Bu hesabı sil", role: .destructive) { showDelete = true }
                    .font(.brand(.footnote, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
        }
        .sheet(isPresented: $showDelete) {
            DeleteAccountView()
        }
        .glassCard(cornerRadius: 28, padding: 28)
        .frame(maxWidth: 460)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppBackground())
    }
}

/// Erişimi kapanmış ofisin yöneticisi: abonelik ekranı, çıkış ve hesap silme.
struct InactiveAdminView: View {
    @Environment(SessionStore.self) private var session
    let officeName: String
    @State private var showDelete = false

    var body: some View {
        VStack(spacing: 0) {
            Text(session.office?.isTrial == true
                 ? "\(officeName) ofisinin 7 günlük denemesi bitti."
                 : "\(officeName) ofisinin aboneliği sona erdi.")
                .font(.brand(.footnote, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.thinMaterial)
            SubscribeView(showsClose: false)
            HStack {
                Button("Çıkış Yap") { session.signOut() }
                Spacer()
                Button("Hesabı sil", role: .destructive) { showDelete = true }
            }
            .font(.brand(.footnote, weight: .medium))
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .background(AppBackground())
        .sheet(isPresented: $showDelete) { DeleteAccountView() }
    }
}
