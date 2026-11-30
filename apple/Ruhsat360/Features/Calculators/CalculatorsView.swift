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

/// iPhone'da sekme çubuğunda yer kalmadığı için hesaplayıcılara ana sayfadan
/// ulaşılır (iPad ve Mac'te kenar çubuğunda ayrı bölüm var).
struct CalculatorLinksCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hesaplayıcılar").font(.brand(.headline, weight: .semibold))
            NavigationLink {
                RuhsatHesapView()
            } label: {
                CalculatorRow(title: "Ruhsat Hesap", detail: "Emsal, TAKS, alan, otopark, sığınak", systemImage: "building.columns")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Divider()
            NavigationLink {
                SuDeposuView()
            } label: {
                CalculatorRow(title: "Su Deposu", detail: "Yağmur, kullanım ve yangın suyu", systemImage: "drop")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .glassCard()
    }
}
