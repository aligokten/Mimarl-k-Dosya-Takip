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
                StatusView(
                    title: "Ofis kaydı bulunamadı",
                    message: "\(email) hesabı henüz bir Ruhsat360 ofisine bağlı değil. "
                        + "Ofisinize davet edildiyseniz ilk girişinizi panel.ruhsat360.com üzerinden yapın; "
                        + "ardından uygulamayı kullanabilirsiniz.",
                    showsDelete: true
                )
            case .inactive(let officeName):
                // App Store kuralları gereği burada satın almaya yönlendiren
                // buton veya bağlantı bulunmaz.
                StatusView(
                    title: "Ofis erişimi aktif değil",
                    message: "\(officeName) ofisinin Ruhsat360 erişimi şu an aktif değil. "
                        + "Ayrıntılar için ofis yöneticinizle görüşün."
                )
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
