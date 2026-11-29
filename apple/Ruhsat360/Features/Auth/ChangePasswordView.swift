import SwiftUI

/// İlk girişte geçici şifrenin değiştirilmesi.
struct ChangePasswordView: View {
    @Environment(SessionStore.self) private var session
    @State private var password = ""
    @State private var confirm = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BrandHeader()
                    .padding(.bottom, 4)
                Text("Yeni şifrenizi belirleyin")
                    .font(.brand(.title2, weight: .bold))
                    .foregroundStyle(Brand.ink)
                Text("Yöneticinizin verdiği geçici şifre yerine kendi şifrenizi belirleyin.")
                    .font(.brand(.callout))
                    .foregroundStyle(Brand.muted)

                SecureField("Yeni şifre (en az 6 karakter)", text: $password)
                    .textContentType(.newPassword)
                SecureField("Yeni şifre (tekrar)", text: $confirm)
                    .textContentType(.newPassword)
                    .onSubmit(save)

                if let errorMessage {
                    Text(errorMessage).font(.brand(.callout)).foregroundStyle(Brand.red)
                }

                Button(action: save) {
                    if busy { ProgressView().tint(.white) } else { Text("Şifreyi Kaydet") }
                }
                .buttonStyle(.brandPrimary)
                .disabled(busy)

                Button("Çıkış Yap") { session.signOut() }
                    .buttonStyle(.brandSecondary)
            }
            .textFieldStyle(.brand)
            .glassCard(cornerRadius: 28, padding: 28)
            .frame(maxWidth: 460)
            .padding(.horizontal, 20)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .background(AppBackground())
    }

    private func save() {
        guard password.count >= 6 else {
            errorMessage = "Şifre en az 6 karakter olmalı."
            return
        }
        guard password == confirm else {
            errorMessage = "Şifreler eşleşmiyor."
            return
        }
        busy = true
        errorMessage = nil
        Task {
            do {
                try await session.changePassword(to: password)
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }
}
