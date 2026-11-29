import SwiftUI

/// Oturum durumuna göre doğru ekranı gösterir.
struct RootView: View {
    @Environment(SessionStore.self) private var session

    var body: some View {
        Group {
            switch session.phase {
            case .loading:
                ProgressView("Yükleniyor…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signedOut:
                SignInView()
            case .noOffice(let email):
                StatusView(
                    title: "Ofis kaydı bulunamadı",
                    message: "\(email) hesabı henüz bir Ruhsat360 ofisine bağlı değil. "
                        + "Ofisinize davet edildiyseniz ilk girişinizi panel.ruhsat360.com üzerinden yapın; "
                        + "ardından uygulamayı kullanabilirsiniz."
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

    var body: some View {
        VStack(spacing: 20) {
            BrandHeader()
            Text(title)
                .font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if showsRetry {
                Button("Tekrar Dene") { Task { await session.reload() } }
                    .buttonStyle(.borderedProminent)
            }
            Button("Çıkış Yap") { session.signOut() }
                .buttonStyle(.bordered)
        }
        .padding(32)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
