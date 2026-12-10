import SwiftUI

/// Hesaplayıcılar — web paneldeki Araçlar menüsünün uygulamadaki karşılığı.
struct CalculatorsView: View {
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        RuhsatHesapView()
                    } label: {
                        CalculatorRow(title: "Ruhsat Hesap", detail: "Emsal, TAKS, alan, otopark, sığınak, kat irtifakı ve rapor çıktıları", systemImage: "building.columns")
                    }
                    NavigationLink {
                        SuDeposuView()
                    } label: {
                        CalculatorRow(title: "Su Deposu", detail: "Yağmur suyu, kullanım suyu ve yangın suyu deposu hacmi", systemImage: "drop")
                    }
                }
                .glassRow()
            }
            .scrollContentBackground(.hidden)
            .brandBackground()
            .navigationTitle("Hesaplayıcılar")
            .toolbar {
                ToolbarItemGroup {
                    NotificationsButton(action: onShowNotifications)
                    Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                }
            }
        }
    }
}

struct CalculatorRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Brand.orange)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// iPhone'da sekme çubuğunda yer kalmadığı için araçlara ana sayfadan
/// ulaşılır (iPad ve Mac'te kenar çubuğunda "Araçlar" bölümü var).
struct CalculatorLinksCard: View {
    @Environment(OfficeStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Araçlar").font(.brand(.headline, weight: .semibold))
            link(title: store.isAdmin ? "Ekip ve İzin" : "İzinlerim",
                 detail: store.isAdmin ? "Üyeler, davet ve izin onayları" : "İzin bakiyesi ve talepler",
                 systemImage: "person.3") {
                TeamView(embedded: true)
            }
            Divider()
            link(title: "Uzmanlar", detail: "\(store.professionals.count) uzman · müellif ve taahhütname", systemImage: "person.badge.shield.checkmark") {
                ProfessionalsView(embedded: true)
            }
            Divider()
            link(title: "Şablonlar", detail: "Dilekçe ve taahhütnameyi doldur, PDF al", systemImage: "doc.text") {
                TemplatesView(embedded: true)
            }
            Divider()
            link(title: "Ofis Evrakı", detail: "\(store.officeDocuments.count) evrak · vergi levhası, oda ve yetki belgeleri", systemImage: "folder.badge.person.crop") {
                OfficeDocumentsView(embedded: true)
            }
            Divider()
            link(title: "Mevzuat", detail: "Mevzuat ve imar plan notları", systemImage: "books.vertical") {
                MevzuatView(embedded: true)
            }
            Divider()
            link(title: "Ruhsat Hesap", detail: "Emsal, TAKS, alan, otopark, sığınak", systemImage: "building.columns") {
                RuhsatHesapView()
            }
            Divider()
            link(title: "Su Deposu", detail: "Yağmur, kullanım ve yangın suyu", systemImage: "drop") {
                SuDeposuView()
            }
        }
        .glassCard()
    }

    private func link<D: View>(title: String, detail: String, systemImage: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink {
            destination()
        } label: {
            CalculatorRow(title: title, detail: detail, systemImage: systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
