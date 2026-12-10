import SwiftUI
import AuthenticationServices

/// Ana ekran. iPhone'da alt sekmeler; iPad ve Mac'te web paneldeki gibi
/// sol kenar çubuğu (sidebarAdaptable). Ofis ve hesap bilgileri ayrı sayfada.
struct HomeView: View {
    private func openDeepLink() {
        switch DeepLinkRouter.shared.consume() {
        case .home:
            tab = "home"
        case .notifications:
            showNotifications = true
        case .project:
            // Proje kimliğini Projeler sekmesi tüketir (ilk açılışta da).
            tab = "projects"
            NotificationCenter.default.post(name: DeepLinkRouter.openProject, object: nil)
        case nil:
            break
        }
    }

    @Environment(SessionStore.self) private var session
    @State private var showAccount = false
    @State private var showNotifications = false
    @SceneStorage("home.tab") private var tab = "home"

    /// iPhone sekme çubuğundaki sekmeler (5).
    private static let phoneTabs: Set<String> = ["home", "projects", "contacts", "chat", "search"]

    var body: some View {
        TabView(selection: $tab) {
            Tab("Ana Sayfa", systemImage: "house", value: "home") {
                DashboardView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
            }
            Tab("Projeler", systemImage: "folder", value: "projects") {
                ProjectsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
            }
            Tab("Kişiler", systemImage: "person.2", value: "contacts") {
                ContactsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
            }
            Tab("Sohbet", systemImage: "bubble.left.and.bubble.right", value: "chat") {
                ChatView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
            }
            // iPhone'da sekme çubuğu 5 sekmeyle sınırlı. Fazlası "Diğer" sekmesine
            // düşüp seçimi karıştırdığı için (Ara'ya basınca Sohbet açılması)
            // Ekip ve Araçlar iPhone'da hiç sekme olarak eklenmez; ana sayfadaki
            // Araçlar kartından açılır. iPad ve Mac'te kenar çubuğunda durur.
            if !DashboardView.isPhone {
                Tab(session.isAdmin ? "Ekip" : "İzinlerim", systemImage: "person.3", value: "team") {
                    TeamView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                }
                TabSection("Araçlar") {
                    Tab("Uzmanlar", systemImage: "person.badge.shield.checkmark", value: "professionals") {
                        ProfessionalsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                    }
                    Tab("Şablonlar", systemImage: "doc.text", value: "templates") {
                        TemplatesView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                    }
                    Tab("Ofis Evrakı", systemImage: "folder.badge.person.crop", value: "officeDocuments") {
                        OfficeDocumentsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                    }
                    Tab("Mevzuat", systemImage: "books.vertical", value: "mevzuat") {
                        MevzuatView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                    }
                    Tab("Hesaplayıcılar", systemImage: "function", value: "tools") {
                        CalculatorsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                    }
                }
            }
            Tab(value: "search", role: .search) {
                SearchView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // iPad ve Mac kenar çubuğunun tepesinde logo (web panelinin sol üstü gibi).
        .tabViewSidebarHeader {
            BrandLogo(height: 30)
                .padding(.vertical, 6)
        }
        .environment(session.officeData)
        // Sohbet bildirimine dokununca Sohbet sekmesi açılır.
        .onAppear {
            if DashboardView.isPhone && !Self.phoneTabs.contains(tab) { tab = "home" }
            if PushManager.shared.consumePendingChat() { tab = "chat" }
            openDeepLink()
        }
        // Widget'a dokununca ilgili ekran açılır.
        .onReceive(NotificationCenter.default.publisher(for: DeepLinkRouter.route)) { _ in
            openDeepLink()
        }
        .onReceive(NotificationCenter.default.publisher(for: PushManager.openChat)) { _ in
            _ = PushManager.shared.consumePendingChat()
            tab = "chat"
        }
        .sheet(isPresented: $showAccount) {
            AccountView()
        }
        .sheet(isPresented: $showNotifications) {
            NotificationsView()
                .environment(session.officeData)
        }
    }
}

struct AccountView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.dark.rawValue
    @State private var showDelete = false
    @State private var linking = false
    @State private var linkMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            Form {
                Group {
                if let office = session.office {
                    Section("Ofis") {
                        LabeledContent("Ad", value: office.name)
                        if let plan = office.plan {
                            LabeledContent("Paket", value: plan)
                        }
                    }
                }
                if let member = session.member {
                    ProfileSection(member: member)
                }
                Section {
                    ProviderRow(title: "E-posta ve şifre", systemImage: "envelope", linked: session.linkedProviders.contains("password"))
                    ProviderRow(title: "Google", systemImage: "g.circle", linked: session.linkedProviders.contains("google.com"))
                    if session.isAppleLinked {
                        ProviderRow(title: "Apple", systemImage: "apple.logo", linked: true)
                    } else {
                        SignInWithAppleButton(.continue) { request in
                            session.prepareAppleRequest(request)
                        } onCompletion: { result in
                            linkApple(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .frame(height: 40)
                        .disabled(linking)
                    }
                    if let linkMessage {
                        Text(linkMessage)
                            .font(.brand(.footnote))
                            .foregroundStyle(Brand.red)
                    }
                } header: {
                    Text("Giriş yöntemleri")
                } footer: {
                    if !session.isAppleLinked {
                        Text("Apple hesabınızı bağlarsanız uygulamaya Apple ile de giriş yapabilirsiniz.")
                    }
                }
                SubscriptionSection()
                Section("Yasal ve destek") {
                    Link(destination: LegalLinks.privacy) { Label("Gizlilik Politikası", systemImage: "hand.raised") }
                    Link(destination: LegalLinks.kvkk) { Label("KVKK Aydınlatma Metni", systemImage: "doc.text") }
                    Link(destination: LegalLinks.terms) { Label("Kullanım Şartları", systemImage: "doc.plaintext") }
                    Link(destination: LegalLinks.support) { Label("Destek: info@ruhsat360.com", systemImage: "envelope") }
                }
                Section("Görünüm") {
                    Picker("Tema", selection: $appearance) {
                        ForEach(AppearancePreference.allCases) { item in
                            Text(item.label).tag(item.rawValue)
                        }
                    }
                }
                Section {
                    Button("Çıkış Yap", role: .destructive) {
                        dismiss()
                        session.signOut()
                    }
                }
                Section {
                    Button("Hesabı Sil", role: .destructive) { showDelete = true }
                } footer: {
                    Text("Hesabınızı ve kişisel verilerinizi kalıcı olarak siler.")
                }
                }
                .glassRow()

                Section {
                    AboutFooter()
                }
                .listRowBackground(Color.clear)
            }
            .formStyle(.grouped)
            .brandBackground()
            .sheet(isPresented: $showDelete) {
                DeleteAccountView()
            }
            .navigationTitle("Hesap")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private func linkApple(_ result: Result<ASAuthorization, Error>) {
        linking = true
        linkMessage = nil
        Task {
            do {
                _ = try await session.completeApple(result, mode: .link)
            } catch is SessionStore.AppleCancelled {
            } catch {
                linkMessage = error.localizedDescription
            }
            linking = false
        }
    }
}

private struct ProviderRow: View {
    let title: String
    let systemImage: String
    let linked: Bool

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text(linked ? "Bağlı" : "Bağlı değil")
                .font(.brand(.caption, weight: .semibold))
                .foregroundStyle(linked ? Brand.emerald : Brand.muted)
        }
    }
}


/// Profil: ad, telefon, unvan düzenlenebilir; e-posta ve rol salt okunur.
private struct ProfileSection: View {
    @Environment(SessionStore.self) private var session
    let member: Member

    @State private var name: String
    @State private var phone: String
    @State private var title: String
    @State private var saving = false
    @State private var message: String?

    init(member: Member) {
        self.member = member
        _name = State(initialValue: member.displayName)
        _phone = State(initialValue: member.phone ?? "")
        _title = State(initialValue: member.title ?? "")
    }

    private var changed: Bool {
        name != member.displayName || phone != (member.phone ?? "") || title != (member.title ?? "")
    }

    var body: some View {
        Section {
            TextField("Ad soyad", text: $name)
                .textContentType(.name)
            TextField("Telefon", text: $phone)
                .textContentType(.telephoneNumber)
                #if os(iOS)
                .keyboardType(.phonePad)
                #endif
            TextField("Unvan (ör. Mimar)", text: $title)
            LabeledContent("E-posta", value: member.email)
            LabeledContent("Rol", value: member.roleLabel)
            if changed {
                Button {
                    save()
                } label: {
                    if saving { ProgressView() } else { Text("Profili Kaydet") }
                }
                .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let message {
                Text(message).font(.brand(.footnote)).foregroundStyle(Brand.muted)
            }
        } header: {
            Text("Profil")
        }
    }

    private func save() {
        saving = true
        message = nil
        Task {
            do {
                try await session.updateProfile(displayName: name, phone: phone, title: title)
                message = "Kaydedildi."
            } catch {
                message = error.localizedDescription
            }
            saving = false
        }
    }
}
