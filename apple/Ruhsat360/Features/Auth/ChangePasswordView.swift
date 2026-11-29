import SwiftUI

/// İlk girişte geçici şifrenin değiştirilmesi.
struct ChangePasswordView: View {
    @Environment(SessionStore.self) private var session
    @State private var password = ""
    @State private var confirm = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BrandHeader().frame(maxWidth: .infinity)
            Text("Yeni şifrenizi belirleyin")
                .font(.title2.bold())
            Text("Yöneticinizin verdiği geçici şifre yerine kendi şifrenizi belirleyin.")
                .font(.callout)
                .foregroundStyle(.secondary)

            SecureField("Yeni şifre (en az 6 karakter)", text: $password)
                .textContentType(.newPassword)
            SecureField("Yeni şifre (tekrar)", text: $confirm)
                .textContentType(.newPassword)
                .onSubmit(save)

            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red)
            }

            Button(action: save) {
                Text("Şifreyi Kaydet").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(busy)

            Button("Çıkış Yap") { session.signOut() }
                .frame(maxWidth: .infinity)
        }
        .textFieldStyle(.roundedBorder)
        .padding(32)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
