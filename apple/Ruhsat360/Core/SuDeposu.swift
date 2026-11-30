import Foundation

// Su deposu hesapları — web: webapp/src/suDeposu.ts ile birebir aynı.
// Katsayılar gizli sabit değildir: arayüzde görünür, düzenlenebilir ve
// her hesap adım adım gösterilir (ruhsat eki olacak hesap denetlenebilmeli).

enum SuDeposu {
    struct Adim: Identifiable {
        let id = UUID()
        let etiket: String
        let ifade: String
        let sonuc: String
    }

    static func m3(_ litre: Double) -> Double { (litre / 1000 * 100).rounded() / 100 }

    static func say(_ value: Double, _ basamak: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(0...basamak)).locale(Locale(identifier: "tr_TR")))
    }

    // MARK: 1) Yağmur suyu — RG 23.06.2017/30105, TS EN 16941-1

    struct CatiTipi: Identifiable, Hashable { let id: String; let ad: String; let e: Double }
    static let catiTipleri = [
        CatiTipi(id: "egimli", ad: "Eğimli sert çatı (kiremit, metal)", e: 0.9),
        CatiTipi(id: "duz", ad: "Düz çatı (beton, çakıl kaplı)", e: 0.8),
        CatiTipi(id: "yesil", ad: "Yeşil çatı (ekstansif)", e: 0.4),
        CatiTipi(id: "sert-zemin", ad: "Sert zemin (beton, asfalt)", e: 0.85),
    ]
    static let yagmurDepoOrani = 0.06
    static let yagmurEsikParsel = 2000.0
    static let yagmurEsikCati = 1000.0
    static let yagmurEsikHacim = 7.0

    struct YagmurSonuc { let yillikLitre: Double; let yillikM3: Double; let depoM3: Double; let zorunlu: Bool; let adimlar: [Adim] }

    static func yagmur(catiAlani: Double, yillikYagis: Double, akis: Double, filtre: Double, parselAlani: Double, depoOrani: Double = yagmurDepoOrani) -> YagmurSonuc {
        let yillikLitre = catiAlani * yillikYagis * akis * filtre
        let depoLitre = yillikLitre * depoOrani
        let depoM3 = m3(depoLitre)
        let zorunlu = depoM3 > yagmurEsikHacim && (parselAlani > yagmurEsikParsel || catiAlani > yagmurEsikCati)
        return YagmurSonuc(
            yillikLitre: yillikLitre, yillikM3: m3(yillikLitre), depoM3: depoM3, zorunlu: zorunlu,
            adimlar: [
                Adim(etiket: "Yıllık toplanabilir yağmur suyu",
                     ifade: "\(say(catiAlani)) m² × \(say(yillikYagis)) mm × \(say(akis)) × \(say(filtre))",
                     sonuc: "\(say(yillikLitre, 0)) L/yıl  (\(say(m3(yillikLitre))) m³/yıl)"),
                Adim(etiket: "Asgari depo hacmi (yıllık miktarın %\(say(depoOrani * 100))'sı)",
                     ifade: "\(say(yillikLitre, 0)) L × \(say(depoOrani))",
                     sonuc: "\(say(depoLitre, 0)) L  =  \(say(depoM3)) m³"),
            ]
        )
    }

    // MARK: 2) Kullanım suyu — TS 1258 / TS EN 806, idare esasları

    struct Tuketim: Identifiable, Hashable { let id: String; let ad: String; let deger: Double; let kaynak: String }
    static let tuketimOnTanimlari = [
        Tuketim(id: "konut-kuvet", ad: "Konut — küvetli", deger: 100, kaynak: "TS 1258"),
        Tuketim(id: "konut-dus", ad: "Konut — duşlu", deger: 80, kaynak: "TS 1258"),
        Tuketim(id: "konut-banyosuz", ad: "Konut — banyosuz", deger: 60, kaynak: "TS 1258"),
        Tuketim(id: "konut-pratik", ad: "Konut — yaygın uygulama", deger: 150, kaynak: "Yaygın mühendislik pratiği"),
        Tuketim(id: "ofis", ad: "Ofis / büro", deger: 50, kaynak: "Yaygın pratik (40–60 L)"),
    ]

    struct KullanimSonuc { let kisiSayisi: Double; let gunlukLitre: Double; let depoM3: Double; let adimlar: [Adim] }

    static func kullanim(bagimsizBolum: Double, kisiBasinaDaire: Double, kisiBasiTuketim: Double, depolamaGunu: Double, guvenlikPayi: Double) -> KullanimSonuc {
        let kisi = bagimsizBolum * kisiBasinaDaire
        let gunluk = kisi * kisiBasiTuketim
        let depoLitre = gunluk * depolamaGunu * (1 + guvenlikPayi)
        return KullanimSonuc(
            kisiSayisi: kisi, gunlukLitre: gunluk, depoM3: m3(depoLitre),
            adimlar: [
                Adim(etiket: "Kullanıcı sayısı", ifade: "\(say(bagimsizBolum, 0)) bağımsız bölüm × \(say(kisiBasinaDaire)) kişi", sonuc: "\(say(kisi, 0)) kişi"),
                Adim(etiket: "Günlük su ihtiyacı", ifade: "\(say(kisi, 0)) kişi × \(say(kisiBasiTuketim)) L/kişi·gün", sonuc: "\(say(gunluk, 0)) L/gün  (\(say(m3(gunluk))) m³/gün)"),
                Adim(etiket: "Depo hacmi (\(say(depolamaGunu)) günlük, %\(say(guvenlikPayi * 100)) güvenlik payı)",
                     ifade: "\(say(gunluk, 0)) L × \(say(depolamaGunu)) × \(say(1 + guvenlikPayi))",
                     sonuc: "\(say(depoLitre, 0)) L  =  \(say(m3(depoLitre))) m³"),
            ]
        )
    }

    // MARK: 3) Yangın suyu — BYKHY Madde 92, Ek-8

    struct TehlikeSinifi: Identifiable, Hashable {
        let id: String; let ad: String; let sureDk: Double; let dolapLdk: Double; let hidrantLdk: Double
        let yogunluk: Double; let etkiAlani: Double
    }
    static let tehlikeSiniflari = [
        TehlikeSinifi(id: "LH", ad: "Düşük tehlike (LH)", sureDk: 30, dolapLdk: 100, hidrantLdk: 400, yogunluk: 2.25, etkiAlani: 84),
        TehlikeSinifi(id: "OH1", ad: "Orta tehlike 1 (OH1)", sureDk: 60, dolapLdk: 100, hidrantLdk: 400, yogunluk: 5, etkiAlani: 72),
        TehlikeSinifi(id: "OH2", ad: "Orta tehlike 2 (OH2)", sureDk: 60, dolapLdk: 100, hidrantLdk: 1000, yogunluk: 5, etkiAlani: 144),
        TehlikeSinifi(id: "OH3", ad: "Orta tehlike 3 (OH3)", sureDk: 60, dolapLdk: 100, hidrantLdk: 1000, yogunluk: 5, etkiAlani: 216),
        TehlikeSinifi(id: "OH4", ad: "Orta tehlike 4 (OH4)", sureDk: 60, dolapLdk: 100, hidrantLdk: 1000, yogunluk: 5, etkiAlani: 360),
        TehlikeSinifi(id: "HHP1", ad: "Yüksek tehlike 1 (HHP1)", sureDk: 90, dolapLdk: 200, hidrantLdk: 1500, yogunluk: 7.5, etkiAlani: 260),
        TehlikeSinifi(id: "HHP2", ad: "Yüksek tehlike 2 (HHP2)", sureDk: 90, dolapLdk: 200, hidrantLdk: 1500, yogunluk: 10, etkiAlani: 260),
        TehlikeSinifi(id: "HHP3", ad: "Yüksek tehlike 3 (HHP3)", sureDk: 90, dolapLdk: 200, hidrantLdk: 1500, yogunluk: 12.5, etkiAlani: 260),
    ]
    static let sadeceCevreHidrantDebi = 1900.0
    static let sadeceCevreHidrantSure = 90.0

    struct YanginSonuc { let sprinklerLdk: Double; let toplamLdk: Double; let depoM3: Double; let adimlar: [Adim]; let uyari: String? }

    static func yangin(sprinklerVar: Bool, dolapVar: Bool, hidrantVar: Bool, yogunluk: Double, etkiAlani: Double, dolapLdk: Double, hidrantLdk: Double, sureDk: Double) -> YanginSonuc {
        let sprinkler = sprinklerVar ? yogunluk * etkiAlani : 0
        let dolap = dolapVar ? dolapLdk : 0
        let hidrant = hidrantVar ? hidrantLdk : 0
        let toplam = sprinkler + dolap + hidrant
        let depoLitre = toplam * sureDk
        var adimlar: [Adim] = []
        if sprinklerVar {
            adimlar.append(Adim(etiket: "Yağmurlama (sprinkler) debisi — Ek-8/B", ifade: "\(say(yogunluk)) mm/dk × \(say(etkiAlani)) m²", sonuc: "\(say(sprinkler, 0)) L/dk"))
        }
        if dolapVar {
            adimlar.append(Adim(etiket: "Yangın dolabı debisi — Ek-8/C", ifade: "\(say(dolap, 0)) L/dk", sonuc: "\(say(dolap, 0)) L/dk"))
        }
        if hidrantVar {
            adimlar.append(Adim(etiket: "Hidrant debisi — Ek-8/C", ifade: "\(say(hidrant, 0)) L/dk", sonuc: "\(say(hidrant, 0)) L/dk"))
        }
        let parts = [sprinklerVar ? say(sprinkler, 0) : nil, dolapVar ? say(dolap, 0) : nil, hidrantVar ? say(hidrant, 0) : nil].compactMap { $0 }
        adimlar.append(Adim(etiket: "Toplam tasarım debisi", ifade: parts.joined(separator: " + "), sonuc: "\(say(toplam, 0)) L/dk"))
        adimlar.append(Adim(etiket: "Depo hacmi (Madde 92 — \(say(sureDk, 0)) dakika)", ifade: "\(say(toplam, 0)) L/dk × \(say(sureDk, 0)) dk", sonuc: "\(say(depoLitre, 0)) L  =  \(say(m3(depoLitre))) m³"))

        var uyari: String?
        if !sprinklerVar && !dolapVar && !hidrantVar {
            uyari = "En az bir sulu söndürme sistemi seçin."
        } else if !sprinklerVar && !dolapVar && hidrantVar {
            let ozel = m3(sadeceCevreHidrantDebi * sadeceCevreHidrantSure)
            uyari = "Yapıda yalnızca çevre hidrant sistemi varsa Madde 92 en az \(say(sadeceCevreHidrantDebi, 0)) L/dk debiyi \(say(sadeceCevreHidrantSure, 0)) dk karşılayacak kapasite arar (\(say(ozel)) m³). Bu durumda büyük olan hacim esas alınır."
        }
        return YanginSonuc(sprinklerLdk: sprinkler, toplamLdk: toplam, depoM3: m3(depoLitre), adimlar: adimlar, uyari: uyari)
    }
}
