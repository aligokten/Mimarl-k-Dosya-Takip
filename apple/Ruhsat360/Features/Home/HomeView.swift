import SwiftUI

/// Ana ekran: projeler. Ofis ve hesap bilgileri ayrı bir sayfada.
struct HomeView: View {
    @Environment(SessionStore.self) private var session
    @State private var showAccount = false

    var body: some View {
        ProjectsView(onShowAccount: { showAccount = true })
            .environment(session.officeData)
            .sheet(isPresented: $showAccount) {
                AccountView()
            }
    }
}

struct AccountView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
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
                Section {
                    Button("Çıkış Yap", role: .destructive) {
                        dismiss()
                        session.signOut()
                    }
                }
            }
            .formStyle(.grouped)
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
