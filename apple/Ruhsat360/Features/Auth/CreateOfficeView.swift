import SwiftUI

/// Ofisi olmayan hesap: e-posta doğrulaması (gerekirse) ve 7 günlük deneme
/// ile yeni ofis oluşturma. Davetli çalışanlar için açıklama da burada.
struct CreateOfficeView: View {
    @Environment(SessionStore.self) private var session
    let email: String

    @State private var verified = false
    @State private var officeName = ""
    @State private var displayName = ""
    @State private var phone = ""
    @State private var accepted = false
    @State private var busy = false
    @State private var message: String?
    @State private var errorMessage: String?
    @State private var showDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BrandHeader().padding(.bottom, 4)
                if verified {
                    createForm
                } else {
                    verifyStep
                }
                if let errorMessage {
                    Text(errorMessage).font(.brand(.callout)).foregroundStyle(Brand.red)
                }
                Divider()
                Text("Ofisinize davet edildiyseniz ofis oluşturmayın: yöneticinizin verdiği e-posta ve geçici şifreyle giriş yapın.")
                    .font(.brand(.footnote)).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Çıkış Yap") { session.signOut() }
                    Spacer()
                    Button("Bu hesabı sil", role: .destructive) { showDelete = true }
                }
                .font(.brand(.footnote, weight: .medium))
            }
            .glassCard(cornerRadius: 28, padding: 28)
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .background(AppBackground())
        .sheet(isPresented: $showDelete) { DeleteAccountView() }
        .task { verified = await session.refreshEmailVerification() }
    }

    private var verifyStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("E-postanızı doğrulayın")
                .font(.brand(.title2, weight: .bold)).foregroundStyle(Brand.ink)
            Text("\(email) adresine bir doğrulama bağlantısı gönderdik. Bağlantıya tıkladıktan sonra aşağıdaki düğmeye basın.")
                .font(.brand(.callout)).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                run {
                    verified = await session.refreshEmailVerification()
                    if !verified { errorMessage = "E-posta henüz doğrulanmamış görünüyor. Gelen kutunuzu (ve gereksiz klasörünü) kontrol edin." }
                }
            } label: {
                if busy { ProgressView().tint(.white) } else { Text("Doğruladım") }
            }
            .buttonStyle(.brandPrimary)
            Button("Bağlantıyı tekrar gönder") {
                run {
                    try await session.resendVerificationEmail()
                    message = "Doğrulama e-postası yeniden gönderildi."
                }
            }
            .buttonStyle(.brandSecondary)
            if let message { Text(message).font(.brand(.footnote)).foregroundStyle(Brand.emerald) }
        }
    }

    private var createForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ofisinizi oluşturun")
                .font(.brand(.title2, weight: .bold)).foregroundStyle(Brand.ink)
            Text("7 gün boyunca tüm özellikleri ücretsiz deneyin. Kart bilgisi istenmez; deneme bitince devam etmek için abone olursunuz.")
                .font(.brand(.callout)).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                TextField("Ofis adı (ör. Örnek Mimarlık)", text: $officeName)
                    .textContentType(.organizationName)
                TextField("Adınız soyadınız", text: $displayName)
                    .textContentType(.name)
                TextField("Telefon (isteğe bağlı)", text: $phone)
                    .textContentType(.telephoneNumber)
                    #if os(iOS)
                    .keyboardType(.phonePad)
                    #endif
            }
            .textFieldStyle(.brand)
            Toggle(isOn: $accepted) {
                Text("[Kullanım Şartları](\(LegalLinks.terms.absoluteString))'nı kabul ediyorum; [Gizlilik Politikası](\(LegalLinks.privacy.absoluteString)) ve [KVKK Aydınlatma Metni](\(LegalLinks.kvkk.absoluteString))'ni okudum.")
                    .font(.brand(.footnote))
                    .tint(Brand.orange)
            }
            #if os(iOS)
            .toggleStyle(.switch)
            #else
            .toggleStyle(.checkbox)
            #endif
            Button {
                run {
                    try await session.createTrialOffice(
                        officeName: officeName.trimmingCharacters(in: .whitespacesAndNewlines),
                        displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                        phone: phone.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
            } label: {
                if busy { ProgressView().tint(.white) } else { Text("7 Gün Ücretsiz Başla") }
            }
            .buttonStyle(.brandPrimary)
            .disabled(busy || !accepted || officeName.trimmingCharacters(in: .whitespaces).count < 2 || displayName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        Task {
            do { try await action() } catch { errorMessage = error.localizedDescription }
            busy = false
        }
    }
}

/// Yeni ofis için e-posta ile hesap açma (Apple ve Google giriş ekranında).
struct SignUpView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("E-posta", text: $email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Şifre (en az 6 karakter)", text: $password)
                        .textContentType(.newPassword)
                    SecureField("Şifre (tekrar)", text: $confirm)
                        .textContentType(.newPassword)
                } footer: {
                    Text("Hesabı açtıktan sonra e-postanıza gelen bağlantıyla adresinizi doğrulayın; ardından ofisinizi oluşturup 7 gün ücretsiz denersiniz.")
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Brand.red) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Yeni Ofis Hesabı")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Hesap Aç", action: signUp)
                            .disabled(email.isEmpty || password.count < 6 || password != confirm)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private func signUp() {
        busy = true
        errorMessage = nil
        Task {
            do {
                try await session.signUp(email: email, password: password)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }
}
