import SwiftUI

/// Yeni ofis için ilk adımlar (web: OnboardingCard). Yalnızca yöneticiye,
/// adımlar bitene ya da kart kapatılana kadar görünür.
struct OnboardingCard: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    @AppStorage("onboarding.hiddenOffices") private var hiddenOffices = ""

    private struct Step: Identifiable {
        let id: String
        let title: String
        let detail: String
        let done: Bool
    }

    private var steps: [Step] {
        [
            Step(id: "team", title: "Ekibinizi davet edin",
                 detail: DashboardView.isPhone ? "Ana Sayfa › Araçlar › Ekip ve İzin" : "Kenar çubuğu › Ekip",
                 done: store.members.count + store.invites.count > 1),
            Step(id: "contact", title: "İlk kişiyi ekleyin", detail: "Kişiler › +", done: !store.contacts.isEmpty),
            Step(id: "project", title: "İlk projenizi oluşturun", detail: "Projeler › +", done: !store.projects.isEmpty),
            Step(id: "document", title: "İlk evrakı kaydedin", detail: "Proje › Evraklar › Belge Tara ya da Dosya",
                 done: store.projects.contains { !$0.documents.isEmpty }),
        ]
    }

    private var officeId: String { session.office?.id ?? "" }
    private var hidden: Bool { hiddenOffices.split(separator: ",").contains(Substring(officeId)) }

    var body: some View {
        let list = steps
        let doneCount = list.filter(\.done).count
        if session.isAdmin, store.projectsLoaded, !hidden, doneCount < list.count {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ofisinizi hazırlayın").font(.brand(.headline, weight: .semibold)).foregroundStyle(Brand.ink)
                        Text("\(doneCount)/\(list.count) adım tamamlandı").font(.brand(.caption)).foregroundStyle(Brand.muted)
                    }
                    Spacer()
                    Button("Gizle") {
                        hiddenOffices = (hiddenOffices.isEmpty ? "" : hiddenOffices + ",") + officeId
                    }
                    .font(.brand(.footnote, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Brand.muted)
                }
                BrandProgressBar(percent: doneCount * 100 / max(list.count, 1))
                ForEach(list) { step in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(step.done ? Brand.emerald : Brand.muted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.title)
                                .font(.brand(.subheadline, weight: .medium))
                                .foregroundStyle(step.done ? Brand.muted : Brand.ink)
                                .strikethrough(step.done)
                            if !step.done {
                                Text(step.detail).font(.brand(.caption)).foregroundStyle(Brand.muted)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
    }
}
