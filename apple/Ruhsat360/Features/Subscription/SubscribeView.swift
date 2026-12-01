import SwiftUI
import StoreKit
#if os(macOS)
import AppKit
#endif

/// Abonelik ekranı (Apple'ın satın alma arayüzü). Ofis yöneticisi için:
/// deneme biterken ya da erişim kapandığında, ayrıca Hesap ekranından.
struct SubscribeView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    var showsClose = true

    @State private var store = SubscriptionStore.shared
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let token = store.appAccountToken {
                    storeView(token: token)
                } else {
                    ContentUnavailableView {
                        Label("Abonelik ekranı açılamadı", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(store.lastError ?? "İnternet bağlantınızı kontrol edip tekrar deneyin.")
                    } actions: {
                        Button("Tekrar Dene") { Task { await prepare() } }
                    }
                }
            }
            .background(AppBackground())
            .toolbar {
                if showsClose {
                    ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
                }
            }
        }
        .task { await prepare() }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 640)
        #endif
    }

    private func prepare() async {
        loading = true
        if let officeId = session.office?.id {
            await store.loadAppAccountToken(officeId: officeId)
        }
        loading = false
    }

    private func storeView(token: UUID) -> some View {
        SubscriptionStoreView(productIDs: SubscriptionStore.productIDs) {
            VStack(spacing: 14) {
                BrandLogo(height: 40)
                Text("Ofisinizle Ruhsat360'a devam edin")
                    .font(.brand(.title2, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Brand.ink)
                VStack(alignment: .leading, spacing: 8) {
                    feature("Tüm ofis tek abonelikle: \(session.office?.maxMembers ?? 10) kullanıcıya kadar", "person.3")
                    feature("iPhone, iPad, Mac ve web paneli", "macbook.and.iphone")
                    feature("Projeler, evrak, ekip, şablon ve sohbet", "folder")
                    feature("İstediğiniz zaman App Store'dan iptal", "xmark.circle")
                }
                .frame(maxWidth: 420, alignment: .leading)
                if let message = store.lastError {
                    Text(message).font(.footnote).foregroundStyle(Brand.red).multilineTextAlignment(.center)
                }
            }
            .padding()
        }
        .subscriptionStoreControlStyle(.picker)
        .subscriptionStoreButtonLabel(.multiline)
        .storeButton(.visible, for: .restorePurchases)
        .subscriptionStorePolicyDestination(url: LegalLinks.terms, for: .termsOfService)
        .subscriptionStorePolicyDestination(url: LegalLinks.privacy, for: .privacyPolicy)
        .inAppPurchaseOptions { _ in [.appAccountToken(token)] }
        .onInAppPurchaseCompletion { _, result in
            await store.purchaseCompleted(result)
            if session.office?.isActive == true && session.office?.isAppStore == true && showsClose {
                dismiss()
            }
        }
        .tint(Brand.orange)
    }

    private func feature(_ text: String, _ icon: String) -> some View {
        Label {
            Text(text).font(.brand(.subheadline)).foregroundStyle(Brand.ink)
        } icon: {
            Image(systemName: icon).foregroundStyle(Brand.orange)
        }
    }
}

/// Hesap ekranındaki abonelik bölümü (yalnızca ofis yöneticisi).
struct SubscriptionSection: View {
    @Environment(SessionStore.self) private var session
    @State private var showStore = false
    @State private var showManage = false

    var body: some View {
        if session.isAdmin, let office = session.office {
            Section {
                LabeledContent("Paket", value: planText(office))
                if let until = office.accessEndDate?.addingTimeInterval(-1) {
                    LabeledContent(office.isAppStore ? (office.appStoreAutoRenew == false ? "Bitiş" : "Yenileme") : "Bitiş") {
                        Text(until, format: .dateTime.day().month(.wide).year())
                    }
                }
                if office.isAppStore {
                    Button("Aboneliği Yönet") { manage() }
                } else {
                    Button("Abone Ol") { showStore = true }
                        .fontWeight(.semibold)
                }
                Button("Satın Almaları Geri Yükle") {
                    Task { await SubscriptionStore.shared.restore() }
                }
            } header: {
                Text("Abonelik")
            } footer: {
                Text("Abonelik tüm ofisi kapsar; App Store hesabınızdan yönetilir ve iptal edilir.")
            }
            .sheet(isPresented: $showStore) { SubscribeView() }
            #if os(iOS)
            .manageSubscriptionsSheet(isPresented: $showManage)
            #endif
        }
    }

    private func planText(_ office: Office) -> String {
        if office.isTrial {
            if let days = office.daysLeft { return days == 0 ? "Deneme · bugün bitiyor" : "Deneme · \(days) gün kaldı" }
            return "Deneme"
        }
        if office.isAppStore {
            return office.appStoreProductId == SubscriptionStore.yearlyID ? "Yıllık abonelik" : "Aylık abonelik"
        }
        return office.plan ?? "—"
    }

    private func manage() {
        #if os(iOS)
        showManage = true
        #else
        if let url = URL(string: "https://apps.apple.com/account/subscriptions") { NSWorkspace.shared.open(url) }
        #endif
    }
}

/// Ana sayfada, yöneticiye deneme süresini hatırlatan şerit.
struct TrialBanner: View {
    @Environment(SessionStore.self) private var session
    @State private var showStore = false

    var body: some View {
        if session.isAdmin, let office = session.office, office.isTrial, let days = office.daysLeft {
            Button { showStore = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "clock.badge.exclamationmark").font(.title3).foregroundStyle(Brand.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(days == 0 ? "Deneme süreniz bugün bitiyor" : "Deneme sürenizin bitmesine \(days) gün var")
                            .font(.brand(.subheadline, weight: .semibold)).foregroundStyle(Brand.ink)
                        Text("Ofisinizle kesintisiz devam etmek için abone olun.")
                            .font(.brand(.caption)).foregroundStyle(Brand.muted)
                    }
                    Spacer()
                    Text("Abone Ol").font(.brand(.subheadline, weight: .bold)).foregroundStyle(Brand.orange)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassCard()
            .sheet(isPresented: $showStore) { SubscribeView() }
        }
    }
}
