import SwiftUI
import AuthenticationServices

struct SignInView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.colorScheme) private var colorScheme
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var showSignUp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BrandHeader()
                    .padding(.bottom, 4)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Ofis Dosya Takip Sistemi")
                        .font(.brand(.title2, weight: .bold))
                        .foregroundStyle(Brand.ink)
                    Text("Çalışansanız e-posta ve şifrenizle giriş yapın. İlk girişte yöneticinizin verdiği geçici şifreyi kullanın; ardından yeni şifre belirlersiniz.")
                        .font(.brand(.callout))
                        .foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel("E-posta")
                    TextField("ornek@ofis.com", text: $email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                    fieldLabel("Şifre")
                    SecureField("••••••••", text: $password)
                        .textContentType(.password)
                        .onSubmit(signInWithEmail)
                }
                .textFieldStyle(.brand)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.brand(.callout))
                        .foregroundStyle(Brand.red)
                }

                Button(action: signInWithEmail) {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Text("Giriş Yap")
                    }
                }
                .buttonStyle(.brandPrimary)
                .disabled(busy)

                HStack {
                    Rectangle().fill(Brand.hairline).frame(height: 1)
                    Text("veya").font(.brand(.footnote)).foregroundStyle(Brand.muted)
                    Rectangle().fill(Brand.hairline).frame(height: 1)
                }

                Text("Ofis yöneticisiyseniz ya da yeni ofis açacaksanız Apple veya Google ile devam edin")
                    .multilineTextAlignment(.center)
                    .font(.brand(.footnote))
                    .foregroundStyle(Brand.muted)
                    .frame(maxWidth: .infinity)

                SignInWithAppleButton(.signIn) { request in
                    session.prepareAppleRequest(request)
                } onCompletion: { result in
                    run { _ = try await session.completeApple(result, mode: .signIn) }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 46)
                .clipShape(Capsule())
                .disabled(busy)

                Button(action: signInWithGoogle) {
                    HStack(spacing: 8) {
                        Text("G")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(hex: 0x4285F4))
                            .accessibilityHidden(true)
                        Text("Google ile Giriş Yap (Yönetici)")
                    }
                }
                .buttonStyle(.brandSecondary)
                .disabled(busy)

                Button {
                    showSignUp = true
                } label: {
                    Text("Ofisiniz yok mu? **E-posta ile hesap açın, 7 gün ücretsiz deneyin**")
                        .font(.brand(.footnote))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Brand.orange)
                .padding(.top, 4)

                LegalFooter()
                    .padding(.top, 6)
            }
            .glassCard(cornerRadius: 28, padding: 28)
            .frame(maxWidth: 460)
            .padding(.horizontal, 20)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .background(AppBackground())
        .sheet(isPresented: $showSignUp) { SignUpView() }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.brand(.subheadline, weight: .medium))
            .foregroundStyle(Brand.ink)
            .padding(.bottom, -6)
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
            } catch is SessionStore.AppleCancelled {
                // Kullanıcı vazgeçti.
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }
}
