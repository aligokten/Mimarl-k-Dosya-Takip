import SwiftUI

/// Su deposu hesabı — yağmur suyu, kullanım suyu ve yangın suyu.
/// Web'deki SuDeposuModal ile aynı varsayılanlar ve aynı formüller.
struct SuDeposuView: View {
    enum Tur: String, CaseIterable, Identifiable {
        case yagmur = "Yağmur", kullanim = "Kullanım", yangin = "Yangın"
        var id: String { rawValue }
    }

    @State private var tur: Tur = .yagmur

    // Yağmur
    @State private var catiAlani = 1500.0
    @State private var parselAlani = 2500.0
    @State private var yillikYagis = 392.4
    @State private var catiTipi = "duz"
    @State private var akis = 0.8
    @State private var filtre = 0.9

    // Kullanım
    @State private var bagimsiz = 20.0
    @State private var kisiDaire = 4.0
    @State private var onTanim = "konut-pratik"
    @State private var tuketim = 150.0
    @State private var gun = 1.0
    @State private var pay = 0.1

    // Yangın
    @State private var sinif = "OH2"
    @State private var sprinkler = true
    @State private var dolap = true
    @State private var hidrant = true
    @State private var yogunluk = 5.0
    @State private var etkiAlani = 144.0
    @State private var dolapDebi = 100.0
    @State private var hidrantDebi = 1000.0
    @State private var sure = 60.0

    var body: some View {
        Form {
            Picker("Hesap", selection: $tur) {
                ForEach(Tur.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            switch tur {
            case .yagmur: yagmurForm
            case .kullanim: kullanimForm
            case .yangin: yanginForm
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .brandBackground()
        .navigationTitle("Su Deposu")
    }

    // MARK: Yağmur

    @ViewBuilder private var yagmurForm: some View {
        let s = SuDeposu.yagmur(catiAlani: catiAlani, yillikYagis: yillikYagis, akis: akis, filtre: filtre, parselAlani: parselAlani)
        Section {
            NumberRow("Çatı / toplama alanı", value: $catiAlani, unit: "m²")
            NumberRow("Parsel alanı", value: $parselAlani, unit: "m²")
            NumberRow("Yıllık yağış", value: $yillikYagis, unit: "mm")
            Picker("Yüzey tipi", selection: $catiTipi) {
                ForEach(SuDeposu.catiTipleri) { Text($0.ad).tag($0.id) }
            }
            .onChange(of: catiTipi) { _, yeni in
                if let t = SuDeposu.catiTipleri.first(where: { $0.id == yeni }) { akis = t.e }
            }
            NumberRow("Akış katsayısı (e)", value: $akis, unit: "")
            NumberRow("Filtre verimi (η)", value: $filtre, unit: "")
        } header: {
            Text("Girdiler")
        } footer: {
            Text("Yıllık yağış için MGM il ortalamasını kullanın. Yönetmelik: RG 23.06.2017/30105 · TS EN 16941-1.")
        }
        ResultSection(baslik: "Asgari yağmur suyu deposu", hacim: s.depoM3, adimlar: s.adimlar) {
            if s.zorunlu {
                Label("Depo zorunlu: hacim \(SuDeposu.say(SuDeposu.yagmurEsikHacim, 0)) m³ üzerinde ve parsel > \(SuDeposu.say(SuDeposu.yagmurEsikParsel, 0)) m² veya çatı > \(SuDeposu.say(SuDeposu.yagmurEsikCati, 0)) m².", systemImage: "exclamationmark.circle")
                    .foregroundStyle(Brand.orange)
            } else {
                Label("Bu değerlerle depo zorunluluğu eşiği aşılmıyor.", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Kullanım

    @ViewBuilder private var kullanimForm: some View {
        let s = SuDeposu.kullanim(bagimsizBolum: bagimsiz, kisiBasinaDaire: kisiDaire, kisiBasiTuketim: tuketim, depolamaGunu: gun, guvenlikPayi: pay)
        Section {
            NumberRow("Bağımsız bölüm", value: $bagimsiz, unit: "adet")
            NumberRow("Bölüm başına kişi", value: $kisiDaire, unit: "kişi")
            Picker("Tüketim ön tanımı", selection: $onTanim) {
                ForEach(SuDeposu.tuketimOnTanimlari) { Text("\($0.ad) — \(SuDeposu.say($0.deger, 0)) L").tag($0.id) }
                Text("Özel").tag("ozel")
            }
            .onChange(of: onTanim) { _, yeni in
                if let t = SuDeposu.tuketimOnTanimlari.first(where: { $0.id == yeni }) { tuketim = t.deger }
            }
            NumberRow("Kişi başı tüketim", value: $tuketim, unit: "L/gün")
                .onChange(of: tuketim) { _, yeni in
                    if let t = SuDeposu.tuketimOnTanimlari.first(where: { $0.id == onTanim }), t.deger != yeni { onTanim = "ozel" }
                }
            NumberRow("Depolama süresi", value: $gun, unit: "gün")
            NumberRow("Güvenlik payı", value: $pay, unit: "oran")
        } header: {
            Text("Girdiler")
        } footer: {
            if let t = SuDeposu.tuketimOnTanimlari.first(where: { $0.id == onTanim }) {
                Text("Kaynak: \(t.kaynak). İdarenin (belediye / su idaresi) esaslarını kontrol edin.")
            } else {
                Text("İdarenin (belediye / su idaresi) esaslarını kontrol edin.")
            }
        }
        ResultSection(baslik: "Kullanım suyu deposu", hacim: s.depoM3, adimlar: s.adimlar) { EmptyView() }
    }

    // MARK: Yangın

    @ViewBuilder private var yanginForm: some View {
        let s = SuDeposu.yangin(sprinklerVar: sprinkler, dolapVar: dolap, hidrantVar: hidrant, yogunluk: yogunluk, etkiAlani: etkiAlani, dolapLdk: dolapDebi, hidrantLdk: hidrantDebi, sureDk: sure)
        Section {
            Picker("Tehlike sınıfı", selection: $sinif) {
                ForEach(SuDeposu.tehlikeSiniflari) { Text($0.ad).tag($0.id) }
            }
            .onChange(of: sinif) { _, yeni in
                guard let t = SuDeposu.tehlikeSiniflari.first(where: { $0.id == yeni }) else { return }
                yogunluk = t.yogunluk; etkiAlani = t.etkiAlani; dolapDebi = t.dolapLdk; hidrantDebi = t.hidrantLdk; sure = t.sureDk
            }
            Toggle("Yağmurlama (sprinkler)", isOn: $sprinkler)
            Toggle("Yangın dolabı", isOn: $dolap)
            Toggle("Hidrant", isOn: $hidrant)
        } header: {
            Text("Sistem")
        }
        Section {
            if sprinkler {
                NumberRow("Tasarım yoğunluğu", value: $yogunluk, unit: "mm/dk")
                NumberRow("Etki alanı", value: $etkiAlani, unit: "m²")
            }
            if dolap { NumberRow("Dolap debisi", value: $dolapDebi, unit: "L/dk") }
            if hidrant { NumberRow("Hidrant debisi", value: $hidrantDebi, unit: "L/dk") }
            NumberRow("Süre", value: $sure, unit: "dk")
        } header: {
            Text("Katsayılar")
        } footer: {
            Text("Binaların Yangından Korunması Hakkında Yönetmelik, Madde 92 ve Ek-8. Değerler sınıfa göre doldurulur; projeye göre düzenleyebilirsiniz.")
        }
        ResultSection(baslik: "Yangın suyu deposu", hacim: s.depoM3, adimlar: s.adimlar) {
            if let uyari = s.uyari {
                Label(uyari, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Brand.orange)
            }
        }
    }
}

private struct NumberRow: View {
    let title: String
    @Binding var value: Double
    let unit: String

    init(_ title: String, value: Binding<Double>, unit: String) {
        self.title = title
        self._value = value
        self.unit = unit
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, value: $value, format: .number.locale(Locale(identifier: "tr_TR")))
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .frame(maxWidth: 120)
                if !unit.isEmpty {
                    Text(unit).foregroundStyle(.secondary).font(.footnote)
                }
            }
        }
    }
}

private struct ResultSection<Extra: View>: View {
    let baslik: String
    let hacim: Double
    let adimlar: [SuDeposu.Adim]
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(baslik).font(.subheadline).foregroundStyle(.secondary)
                Text("\(SuDeposu.say(hacim)) m³")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Brand.orange)
                    .contentTransition(.numericText())
            }
            .padding(.vertical, 4)
            extra()
            ForEach(adimlar) { adim in
                VStack(alignment: .leading, spacing: 2) {
                    Text(adim.etiket).font(.footnote.weight(.semibold))
                    Text(adim.ifade).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    Text("= \(adim.sonuc)").font(.footnote.monospacedDigit())
                }
                .textSelection(.enabled)
            }
        } header: {
            Text("Sonuç")
        } footer: {
            Text("Ön boyutlandırma içindir; nihai hacim tesisat projesinde mühendis tarafından onaylanmalıdır.")
        }
    }
}
