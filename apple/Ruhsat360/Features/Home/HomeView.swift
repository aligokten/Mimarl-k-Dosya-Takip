import SwiftUI

/// İlk sürüm ana ekranı: ofis ve kullanıcı bilgisi. Modüller (Projeler,
/// Kişiler, Evraklar…) sonraki adımlarda eklenecek.
struct HomeView: View {
    @Environment(SessionStore.self) private var session

    var body: some View {
        NavigationStack {
            List {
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
                    Label("Projeler, Kişiler ve Evraklar yakında burada.", systemImage: "hammer")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(session.office?.name ?? "Ruhsat360")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Çıkış Yap", systemImage: "rectangle.portrait.and.arrow.right") {
                        session.signOut()
                    }
                }
            }
        }
    }
}
