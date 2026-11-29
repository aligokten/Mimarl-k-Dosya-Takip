import SwiftUI

struct SignInView: View {
    @Environment(SessionStore.self) private var session
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BrandHeader()
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)

                Text("Ofis Dosya Takip Sistemi")
                    .font(.title2.bold())
                Text("Çalışansanız e-posta ve şifrenizle giriş yapın. İlk girişte yöneticinizin verdiği geçici şifreyi kullanın; ardından yeni şifre belirlersiniz.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 12) {
                    TextField("E-posta", text: $email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Şifre", text: $password)
                        .textContentType(.password)
                        .onSubmit(signInWithEmail)
                }
                .textFieldStyle(.roundedBorder)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Button(action: signInWithEmail) {
                    Text("Giriş Yap")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy)

                HStack {
                    VStack { Divider() }
                    Text("veya").font(.footnote).foregroundStyle(.secondary)
                    VStack { Divider() }
                }

                Text("Ofis yöneticisiyseniz Google ile girin")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)

                Button(action: signInWithGoogle) {
                    Label("Google ile Giriş Yap (Yönetici)", systemImage: "person.badge.key")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(busy)

                if busy {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(32)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
    }

    private func signInWithEmail() {
        run { try await session.signIn(email: email, password: password) }
    }

    private func signInWithGoogle() {
        run { try await session.signInWithGoogle() }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        Task {
            do {
                try await action()
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }
}
