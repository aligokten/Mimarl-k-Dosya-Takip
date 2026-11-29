import SwiftUI

/// Ana ekran: Projeler ve Kişiler sekmeleri. Ofis ve hesap bilgileri ayrı bir sayfada.
struct HomeView: View {
    @Environment(SessionStore.self) private var session
    @State private var showAccount = false
    @State private var showNotifications = false

    var body: some View {
        TabView {
            ProjectsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                .tabItem { Label("Projeler", systemImage: "folder") }
            ContactsView(onShowAccount: { showAccount = true }, onShowNotifications: { showNotifications = true })
                .tabItem { Label("Kişiler", systemImage: "person.2") }
        }
        .environment(session.officeData)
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
                    Section("Kullanıcı") {
                        LabeledContent("Ad", value: member.displayName)
                        LabeledContent("E-posta", value: member.email)
                        LabeledContent("Rol", value: member.roleLabel)
                    }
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
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}
