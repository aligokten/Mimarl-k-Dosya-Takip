import Foundation

/// Şablon ([ALAN]) doldurma alanları — web: webapp/src/templateTokens.ts ile birebir.
/// Alan adları değişirse iki taraf birlikte güncellenmeli.
enum TemplateTokens {
    typealias Tokens = [String: String]

    static func put(_ tokens: inout Tokens, _ key: String, _ value: String?) {
        if let value, !value.isEmpty { tokens[key] = value }
    }

    /// Web'deki nesne yayılımı gibi: değer boşsa önceki değer de silinir.
    static func override(_ tokens: inout Tokens, _ key: String, _ value: String?) {
        if let value, !value.isEmpty { tokens[key] = value } else { tokens[key] = nil }
    }

    static func project(_ project: Project, contacts: [String: Contact]) -> Tokens {
        let client = project.clientId.flatMap { contacts[$0] }
        let owner = project.landOwnerId.flatMap { contacts[$0] }
        let contractor = project.contractorId.flatMap { contacts[$0] }
        var t: Tokens = [:]
        put(&t, "PROJE ADI", project.name)
        put(&t, "İL", project.province)
        put(&t, "İLÇE", project.district)
        put(&t, "MAHALLE", project.neighborhood)
        put(&t, "ADA", project.ada)
        put(&t, "PARSEL", project.parsel)
        put(&t, "PAFTA", project.pafta)
        put(&t, "BELEDİYE", project.district)
        put(&t, "MÜŞTERİ ADI", client?.name)
        put(&t, "MÜŞTERİ ADRESİ", client?.address)
        put(&t, "MÜŞTERİ TELEFON", client?.phone)
        put(&t, "ARSA SAHİBİ ADI", owner?.name)
        put(&t, "ARSA SAHİBİ TC", owner?.tcNo)
        put(&t, "ARSA SAHİBİ ADRESİ", owner?.address)
        put(&t, "MÜTEAHHİT ADI", contractor?.name)
        put(&t, "MÜTEAHHİT ADRESİ", contractor?.address)
        put(&t, "MÜTEAHHİT TELEFON", contractor?.phone)
        put(&t, "MÜTEAHHİT VERGİ NO", contractor?.taxNo)
        put(&t, "BAŞVURAN ADI", owner?.name ?? client?.name)
        put(&t, "BAŞVURAN TC", owner?.tcNo)
        put(&t, "BAŞVURAN ADRESİ", owner?.address ?? client?.address)
        put(&t, "TELEFON", owner?.phone ?? client?.phone)
        return t
    }

    static func vekil(_ member: OfficeMember) -> Tokens {
        var t: Tokens = [:]
        put(&t, "VEKİL ADI", member.displayName)
        put(&t, "VEKİL ÜNVAN", member.title)
        put(&t, "VEKİL TELEFON", member.phone)
        put(&t, "VEKİL E-POSTA", member.email)
        put(&t, "İMZALAYAN ADI", member.displayName)
        put(&t, "İMZA", member.displayName)
        return t
    }

    static func professional(_ pro: Professional) -> Tokens {
        let fields: [(String, String?)] = [
            ("ADI", pro.name), ("TC", pro.tcNo), ("MESLEK", pro.profession), ("FİRMA", pro.company),
            ("ODA SİCİL NO", pro.odaSicilNo), ("BÜRO TESCİL NO", pro.buroTescilNo),
            ("TELEFON", pro.phone), ("E-POSTA", pro.email), ("ADRESİ", pro.address),
        ]
        var t: Tokens = [:]
        for (suffix, value) in fields {
            put(&t, "MÜELLİF \(suffix)", value)
            put(&t, "FENNİ MESUL \(suffix)", value)
        }
        return t
    }

    /// Taahhütname belgelerindeki önekesiz sade alan adları (web: buildTaahhutnamePlainTokens).
    static func taahhutname(project: Project, contacts: [String: Contact], pro: Professional, date: String?) -> Tokens {
        let owner = project.landOwnerId.flatMap { contacts[$0] }
        var t = self.project(project, contacts: contacts)
        t.merge(professional(pro)) { _, new in new }
        override(&t, "ARSA SAHİBİ", owner?.name)
        override(&t, "ARSA SAHİBİ ADRES", owner?.address)
        override(&t, "UZMAN ADI SOYADI", pro.name)
        override(&t, "ADI SOYADI", pro.name)
        override(&t, "TC NO", pro.tcNo)
        override(&t, "TC", pro.tcNo)
        override(&t, "ADRES", pro.address)
        override(&t, "TELEFON", pro.phone)
        override(&t, "ODA SİCİL NO", pro.odaSicilNo)
        override(&t, "TARİH", date)
        return t
    }

    /// web: format(new Date(), "d MMMM yyyy", { locale: tr })
    static func today() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.dateFormat = "d MMMM yyyy"
        return f.string(from: Date())
    }
}
