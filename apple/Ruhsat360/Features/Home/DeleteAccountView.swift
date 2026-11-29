import SwiftUI

/// Uygulama içinden hesap silme (App Store 5.1.1(v), KVKK silme talebi).
/// Kimlik yeniden doğrulanır, ardından sunucudaki deleteMyAccount çağrılır.
struct DeleteAccountView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var askFinalConfirmation = false
    /// Ofisin başka yöneticisi yoksa: ofis adını yazarak onay adımı.
    @State private var officeToDelete: (name: String, memberCount: Int)?
    @State private var typedOfficeName = ""
    /// Son yeniden doğrulama (sunucu 10 dakikadan eski girişi kabul etmez).
    @State private var lastReauth: Date?

    private var isOwner: Bool {
        guard let office = session.office, let member = session.member else { return false }
        return office.ownerUid == member.uid
    }

    private var typedNameMatches: Bool {
        guard let officeToDelete else { return false }
        let locale = Locale(identifier: "tr_TR")
        return typedOfficeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: locale)
            == officeToDelete.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: locale)
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let officeToDelete {
                        officeStep(officeToDelete)
                    } else {
                        accountStep
                    }
                    if let errorMessage {
                        Section {
                            Label(errorMessage, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Brand.red)
                        }
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle("Hesabı Sil")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { dismiss() }
                        .disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy)
            .confirmationDialog(
                "Hesabınız kalıcı olarak silinecek",
                isPresented: $askFinalConfirmation,
                titleVisibility: .visible
            ) {
                Button("Hesabımı Sil", role: .destructive) { deleteAccount() }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Bu işlem geri alınamaz.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    // MARK: - Adımlar

    @ViewBuilder
    private var accountStep: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Hesabınızı silmek üzeresiniz")
                    .font(.brand(.headline, weight: .bold))
                    .foregroundStyle(Brand.ink)
                Text("Silinenler:")
                    .font(.brand(.subheadline, weight: .semibold))
                bullet("Ruhsat360 giriş hesabınız (\(session.currentEmail ?? "e-posta"))")
                bullet("Ofis üyeliğiniz ve size gelen bildirimler")
                bullet("Bu ve diğer cihazlarınızdaki bildirim kayıtları")
                Text("Ofiste kalanlar:")
                    .font(.brand(.subheadline, weight: .semibold))
                    .padding(.top, 4)
                bullet("Projeler, evraklar ve kişiler ofise aittir; silinmez.")
                bullet("Proje geçmişinde yaptığınız işlemlerin kaydı (adınızla birlikte) ofisin iş kaydı olarak kalır.")
                if isOwner {
                    Text("Ofis sahibisiniz. Ofiste başka bir yönetici varsa sahiplik ona devredilir. Başka yönetici yoksa ofisin tüm verisiyle birlikte silinmesi için ayrıca onayınız istenecek.")
                        .font(.brand(.footnote))
                        .foregroundStyle(Brand.amber)
                        .padding(.top, 4)
                }
            }
            .font(.brand(.subheadline))
            .padding(.vertical, 4)
        }

        Section {
            if session.usesPasswordSignIn {
                SecureField("Şifreniz", text: $password)
                    .textContentType(.password)
            } else {
                Text("Devam ettiğinizde kimliğinizi doğrulamak için Google hesabınızla yeniden giriş yapmanız istenecek.")
                    .font(.brand(.footnote))
                    .foregroundStyle(Brand.muted)
            }
            Button(role: .destructive) {
                errorMessage = nil
                askFinalConfirmation = true
            } label: {
                HStack {
                    Spacer()
                    if busy { ProgressView() } else { Text("Hesabımı Kalıcı Olarak Sil").bold() }
                    Spacer()
                }
            }
            .disabled(busy || (session.usesPasswordSignIn && password.isEmpty))
        } header: {
            Text("Kimlik doğrulama")
        }
    }

    @ViewBuilder
    private func officeStep(_ office: (name: String, memberCount: Int)) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Ofis de silinecek", systemImage: "exclamationmark.octagon.fill")
                    .font(.brand(.headline, weight: .bold))
                    .foregroundStyle(Brand.red)
                Text("\"\(office.name)\" ofisinin sizden başka yöneticisi yok. Hesabınızla birlikte ofis ve tüm verileri (projeler, evraklar, kişiler, şablonlar, ekip üyelikleri) kalıcı olarak silinecek.")
                if office.memberCount > 1 {
                    Text("Ofisteki diğer \(office.memberCount - 1) kişi ofise erişimini kaybedecek.")
                        .foregroundStyle(Brand.amber)
                }
                Text("Ofisi korumak istiyorsanız önce web panelinden bir çalışana yönetici rolü verin; o zaman sahiplik ona devredilir.")
                    .font(.brand(.footnote))
                    .foregroundStyle(Brand.muted)
            }
            .font(.brand(.subheadline))
            .padding(.vertical, 4)
        }

        Section {
            TextField(office.name, text: $typedOfficeName)
                .autocorrectionDisabled()
            Button(role: .destructive) {
                deleteAccount(confirmOfficeName: typedOfficeName)
            } label: {
                HStack {
                    Spacer()
                    if busy { ProgressView() } else { Text("Ofisi ve Hesabımı Sil").bold() }
                    Spacer()
                }
            }
            .disabled(busy || !typedNameMatches)
        } header: {
            Text("Onaylamak için ofis adını yazın")
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(Brand.orange)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - İşlem

    private func deleteAccount(confirmOfficeName: String? = nil) {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        Task {
            do {
                if lastReauth.map({ Date().timeIntervalSince($0) > 5 * 60 }) ?? true {
                    if confirmOfficeName != nil && session.usesPasswordSignIn {
                        // Şifre alanı ilk adımdaydı; süre dolduysa baştan başlat.
                        officeToDelete = nil
                        typedOfficeName = ""
                        throw SignInError("Süre doldu. Şifrenizi girip tekrar deneyin.")
                    }
                    try await session.reauthenticate(password: session.usesPasswordSignIn ? password : nil)
                    lastReauth = Date()
                }
                switch try await session.deleteAccount(confirmOfficeName: confirmOfficeName) {
                case .deleted:
                    dismiss()
                case .needsOfficeConfirmation(let name, let memberCount):
                    officeToDelete = (name, memberCount)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            busy = false
        }
    }
}
