import SwiftUI

// Web panelindeki types.ts ile aynı alanlar. Firestore belgeleri sözlük
// olarak okunur; eksik/eski alanlar güvenli varsayılanlara düşer.

private func field(_ data: [String: Any], _ key: String) -> String? {
    guard let value = data[key] as? String else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

enum ProjectStatus: String, CaseIterable {
    case ongoing = "DEVAM_EDIYOR"
    case completed = "TAMAMLANDI"
    case stopped = "DURDURULDU"

    init(raw: Any?) {
        self = ProjectStatus(rawValue: raw as? String ?? "") ?? .ongoing
    }

    var label: String {
        switch self {
        case .ongoing: return "Devam Ediyor"
        case .completed: return "Tamamlandı"
        case .stopped: return "Durduruldu"
        }
    }

    var color: Color {
        switch self {
        case .ongoing: return Brand.orange
        case .completed: return Brand.blue
        case .stopped: return Brand.slate
        }
    }
}

enum Priority: String, CaseIterable, Identifiable {
    var id: String { rawValue }
    case low = "DUSUK"
    case medium = "ORTA"
    case high = "YUKSEK"

    var label: String {
        switch self {
        case .low: return "Düşük"
        case .medium: return "Orta"
        case .high: return "Yüksek"
        }
    }

    var color: Color {
        switch self {
        case .low: return Brand.emerald
        case .medium: return Brand.amber
        case .high: return Brand.red
        }
    }
}

struct StageTemplate: Identifiable, Hashable {
    let id: String
    let name: String
}

/// offices/{id}/serviceTypes/{id}
struct ServiceType: Identifiable {
    let id: String
    let name: String
    let stages: [StageTemplate]

    init(id: String, data: [String: Any]) {
        self.id = id
        name = field(data, "name") ?? "Hizmet"
        let raw = data["stages"] as? [[String: Any]] ?? []
        stages = raw.compactMap { stage in
            guard let id = field(stage, "id") else { return nil }
            return StageTemplate(id: id, name: field(stage, "name") ?? "Aşama")
        }
    }
}

enum ContactRole: String, CaseIterable, Identifiable {
    case client = "MUSTERI"
    case landOwner = "ARSA_SAHIBI"
    case contractor = "MUTEAHHIT"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .client: return "Müşteri / İş Sahibi"
        case .landOwner: return "Arsa Sahibi"
        case .contractor: return "Müteahhit"
        }
    }

    var shortLabel: String {
        switch self {
        case .client: return "Müşteri"
        case .landOwner: return "Arsa Sahibi"
        case .contractor: return "Müteahhit"
        }
    }

    var color: Color {
        switch self {
        case .client: return Brand.blue
        case .landOwner: return Brand.amber
        case .contractor: return Brand.violet
        }
    }
}

/// offices/{id}/contacts/{id} — web panelindeki Contact ile aynı alanlar.
struct Contact: Identifiable {
    let id: String
    var name: String
    var roles: [ContactRole]
    var phone: String?
    var email: String?
    var address: String?
    var tcNo: String?
    var taxNo: String?
    var poaNo: String?
    var poaDate: String?
    var poaExpiryDate: String?
    var notaryName: String?
    var poaUrl: String?
    /// Web panelinden yüklenen taranmış vekaletname (ofis Storage alanı).
    var poaStoragePath: String?
    var notes: String?
    var createdAt: String?

    init(id: String, data: [String: Any]) {
        self.id = id
        name = field(data, "name") ?? "İsimsiz"
        roles = (data["roles"] as? [String] ?? []).compactMap(ContactRole.init(rawValue:))
        phone = field(data, "phone")
        email = field(data, "email")
        address = field(data, "address")
        tcNo = field(data, "tcNo")
        taxNo = field(data, "taxNo")
        poaNo = field(data, "poaNo")
        poaDate = field(data, "poaDate")
        poaExpiryDate = field(data, "poaExpiryDate")
        notaryName = field(data, "notaryName")
        poaUrl = field(data, "poaUrl")
        poaStoragePath = field(data, "poaStoragePath")
        notes = field(data, "notes")
        createdAt = field(data, "createdAt")
    }

    /// Boş yeni kişi (form için).
    init() {
        id = ""
        name = ""
        roles = []
    }

    /// tel: bağlantısı için yalnızca rakamlar ve +.
    var phoneURL: URL? {
        guard let phone else { return nil }
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }

    var emailURL: URL? {
        guard let email, email.contains("@") else { return nil }
        return URL(string: "mailto:\(email)")
    }

    var mapsURL: URL? {
        guard let address,
              let query = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else { return nil }
        return URL(string: "https://maps.apple.com/?q=\(query)")
    }

    /// Vekaletnamenin bitmesine kalan gün (geçmişse negatif).
    var poaDaysLeft: Int? {
        guard let expiry = DateText.parse(poaExpiryDate) else { return nil }
        let start = Calendar.current.startOfDay(for: Date())
        return Calendar.current.dateComponents([.day], from: start, to: expiry).day
    }

    /// Firestore'a yazılacak alanlar. Boş metin alanları `nil` döner.
    var editableFields: [String: Any?] {
        func clean(_ value: String?) -> String? {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return [
            "name": clean(name),
            "roles": roles.map(\.rawValue),
            "phone": clean(phone),
            "email": clean(email)?.lowercased(),
            "address": clean(address),
            "tcNo": clean(tcNo),
            "taxNo": clean(taxNo),
            "poaNo": clean(poaNo),
            "poaDate": clean(poaDate),
            "poaExpiryDate": clean(poaExpiryDate),
            "notaryName": clean(notaryName),
            "notes": clean(notes),
        ]
    }
}

struct ProjectService: Identifiable {
    let id: String
    let serviceTypeId: String
    let status: ProjectStatus
    let targetDate: String?
    let completedStageIds: Set<String>

    init(data: [String: Any]) {
        id = field(data, "id") ?? UUID().uuidString
        serviceTypeId = field(data, "serviceTypeId") ?? ""
        status = ProjectStatus(raw: data["status"])
        targetDate = field(data, "targetDate")
        completedStageIds = Set(data["completedStageIds"] as? [String] ?? [])
    }
}

struct ProjectDocument: Identifiable {
    let id: String
    let name: String
    let kind: String?
    let url: URL?
    let physicalLocation: String?
    let expiryDate: String?
    let contentType: String?
    let storagePath: String?
    /// Evrakın ait olduğu proje hizmeti (web'deki "Hizmet" seçimi); nil = genel.
    let projectServiceId: String?

    init(data: [String: Any]) {
        id = field(data, "id") ?? UUID().uuidString
        name = field(data, "name") ?? "Evrak"
        projectServiceId = field(data, "projectServiceId")
        contentType = field(data, "contentType")
        storagePath = field(data, "storagePath")
        kind = field(data, "kind")
        url = field(data, "url").flatMap(URL.init(string:))
        physicalLocation = field(data, "physicalLocation")
        expiryDate = field(data, "expiryDate")
    }

    var isPDF: Bool {
        contentType == "application/pdf" || url?.path.lowercased().hasSuffix(".pdf") == true || name.lowercased().hasSuffix(".pdf")
    }

    var isImage: Bool {
        contentType?.hasPrefix("image/") == true && !isCAD
    }

    /// DWG/DXF çizimi.
    var isCAD: Bool {
        if let contentType, ["application/acad", "application/dxf", "image/vnd.dwg", "image/vnd.dxf"].contains(contentType) {
            return true
        }
        let ext = ((storagePath ?? name) as NSString).pathExtension
        return DocumentFileTypes.isCAD(extension: ext)
    }

    var kindLabel: String {
        switch kind {
        case "FIZIKSEL": return "Fiziksel"
        case "IKISI_DE": return "Dijital + Fiziksel"
        default: return "Dijital"
        }
    }
}

struct ProjectNote: Identifiable {
    let id: String
    let text: String
    let authorUid: String?
    let authorName: String
    let createdAt: String?

    init(data: [String: Any]) {
        id = field(data, "id") ?? UUID().uuidString
        text = field(data, "text") ?? ""
        authorUid = field(data, "authorUid")
        authorName = field(data, "authorName") ?? ""
        createdAt = field(data, "createdAt")
    }
}

/// offices/{id}/projects/{id}
struct Project: Identifiable {
    let id: String
    let name: String
    let clientId: String?
    let landOwnerId: String?
    let contractorId: String?
    let province: String?
    let district: String?
    let neighborhood: String?
    let ada: String?
    let parsel: String?
    let pafta: String?
    let address: String?
    let notes: String?
    let status: ProjectStatus
    let priority: Priority?
    let services: [ProjectService]
    let documents: [ProjectDocument]
    let noteList: [ProjectNote]
    let memberIds: [String]
    let authorIds: [String]
    let shareEnabled: Bool
    let shareToken: String?
    let createdAt: String
    let updatedAt: String

    init(id: String, data: [String: Any]) {
        self.id = id
        name = field(data, "name") ?? "İsimsiz proje"
        clientId = field(data, "clientId")
        landOwnerId = field(data, "landOwnerId")
        contractorId = field(data, "contractorId")
        province = field(data, "province")
        district = field(data, "district")
        neighborhood = field(data, "neighborhood")
        ada = field(data, "ada")
        parsel = field(data, "parsel")
        pafta = field(data, "pafta")
        address = field(data, "address")
        notes = field(data, "notes")
        status = ProjectStatus(raw: data["status"])
        priority = (data["priority"] as? String).flatMap(Priority.init(rawValue:))
        services = (data["services"] as? [[String: Any]] ?? []).map(ProjectService.init(data:))
        documents = (data["documents"] as? [[String: Any]] ?? []).map(ProjectDocument.init(data:))
        noteList = (data["noteList"] as? [[String: Any]] ?? [])
            .map(ProjectNote.init(data:))
            .sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
        memberIds = data["memberIds"] as? [String] ?? []
        authorIds = data["authorIds"] as? [String] ?? []
        shareEnabled = data["shareEnabled"] as? Bool ?? false
        shareToken = field(data, "shareToken")
        createdAt = field(data, "createdAt") ?? ""
        updatedAt = field(data, "updatedAt") ?? createdAt
    }

    /// "Milas · Burgaz Mah." gibi kısa konum.
    var locationLine: String {
        [district, neighborhood].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Ada 101 / Parsel 5"
    var parcelLine: String? {
        var parts: [String] = []
        if let ada { parts.append("Ada \(ada)") }
        if let parsel { parts.append("Parsel \(parsel)") }
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }

    /// Tamamlanan ve toplam aşama sayısı — web panelindeki buildPublicShare ile aynı hesap.
    func progress(serviceTypes: [String: ServiceType]) -> (done: Int, total: Int) {
        var total = 0
        var done = 0
        for service in services {
            let stages = serviceTypes[service.serviceTypeId]?.stages ?? []
            if stages.isEmpty {
                total += 1
                if service.status == .completed { done += 1 }
            } else {
                total += stages.count
                done += stages.filter { service.completedStageIds.contains($0.id) }.count
            }
        }
        return (done, total)
    }

    /// Tamamlanma yüzdesi.
    func percent(serviceTypes: [String: ServiceType]) -> Int {
        let (done, total) = progress(serviceTypes: serviceTypes)
        if total > 0 { return Int((Double(done) / Double(total) * 100).rounded()) }
        return status == .completed ? 100 : 0
    }

    /// Devam eden hizmetlerin en yakın hedef tarihi.
    var nextTargetDate: String? {
        services.filter { $0.status == .ongoing }.compactMap(\.targetDate).sorted().first
    }
}

/// offices/{id}/notifications/{id} — web panelindeki AppNotification.
struct AppNotification: Identifiable {
    let id: String
    let kind: String?
    let projectId: String?
    let projectName: String?
    let text: String
    let byName: String
    let read: Bool
    let at: String

    init(id: String, data: [String: Any]) {
        self.id = id
        kind = field(data, "kind")
        projectId = field(data, "projectId")
        projectName = field(data, "projectName")
        text = field(data, "text") ?? ""
        byName = field(data, "byName") ?? ""
        read = data["read"] as? Bool ?? false
        at = field(data, "at") ?? ""
    }

    var title: String {
        switch kind {
        case "IZIN": return "İzin"
        case "HATIRLATMA": return "Hatırlatma"
        case "SOHBET": return "Sohbet şikayeti"
        default: return projectName ?? "Bildirim"
        }
    }

    var icon: String {
        switch kind {
        case "IZIN": return "calendar.badge.clock"
        case "HATIRLATMA": return "alarm"
        case "SOHBET": return "exclamationmark.bubble"
        default: return "folder"
        }
    }
}

/// offices/{id}/projects/{id}/activities/{id}
struct ActivityItem: Identifiable {
    let id: String
    let text: String
    let byName: String
    let at: String?

    init(id: String, data: [String: Any]) {
        self.id = id
        text = field(data, "text") ?? ""
        byName = field(data, "byName") ?? ""
        at = field(data, "at")
    }
}

/// ISO 8601 / yyyy-MM-dd tarihlerini Türkçe kısa biçimde gösterir.
enum DateText {
    /// Yerel takvime göre "yyyy-MM-dd" (web'de saklanan tarih biçimi).
    static func key(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Bugünden bu güne kalan gün (geçmişse negatif); "yyyy-MM-dd" yerel gün olarak okunur.
    static func daysUntil(_ value: String?) -> Int? {
        guard let value, value.count >= 10 else { return nil }
        let parts = value.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let target = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return nil }
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.dateComponents([.day], from: today, to: target).day
    }

    static func parse(_ value: String?) -> Date? {
        guard let value else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withFullDate]
        return iso.date(from: value)
    }

    static func day(_ value: String?) -> String? {
        guard let date = parse(value) else { return value }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "tr_TR")))
    }

    static func dayTime(_ value: String?) -> String? {
        guard let date = parse(value) else { return value }
        return date.formatted(
            .dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier: "tr_TR"))
        )
    }
}


/// offices/{id}/members/{uid} — ekip atama listesi için özet.
struct OfficeMember: Identifiable, Hashable {
    let id: String
    let displayName: String
    let email: String
    let role: String
    let title: String?
    let phone: String?
    let annualLeaveQuota: Int

    init(id: String, data: [String: Any]) {
        self.id = id
        title = field(data, "title")
        phone = field(data, "phone")
        let quota = (data["annualLeaveQuota"] as? NSNumber)?.intValue ?? 0
        annualLeaveQuota = quota > 0 ? quota : LeaveRequest.defaultAnnualDays
        email = field(data, "email") ?? ""
        displayName = field(data, "displayName") ?? (email.isEmpty ? "Üye" : email)
        role = field(data, "role") ?? "STAFF"
    }
}

/// Uzman rolü (web: PROFESSIONAL_ROLE_LABELS).
enum ProfessionalRole: String, CaseIterable, Identifiable {
    case insaat = "INSAAT_MUHENDISI", makina = "MAKINA_MUHENDISI", elektrik = "ELEKTRIK_MUHENDISI"
    case jeoloji = "JEOLOJI_MUHENDISI", jeofizik = "JEOFIZIK_MUHENDISI", geoteknik = "GEOTEKNIK_MUHENDISI"
    case harita = "HARITA_MUHENDISI", peyzaj = "PEYZAJ_MIMARI", muhendis = "MUHENDIS", mimar = "MIMAR"
    case santiyeSefi = "SANTIYE_SEFI", muteahhit = "MUTEAHHIT", diger = "DIGER"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .insaat: return "İnşaat Mühendisi"
        case .makina: return "Makina Mühendisi"
        case .elektrik: return "Elektrik Mühendisi"
        case .jeoloji: return "Jeoloji Mühendisi"
        case .jeofizik: return "Jeofizik Mühendisi"
        case .geoteknik: return "Geoteknik Mühendisi"
        case .harita: return "Harita Mühendisi"
        case .peyzaj: return "Peyzaj Mimarı"
        case .muhendis: return "Mühendis"
        case .mimar: return "Mimar"
        case .santiyeSefi: return "Şantiye Şefi"
        case .muteahhit: return "Müteahhit"
        case .diger: return "Diğer"
        }
    }
}

/// offices/{id}/professionals/{id} — müellif/uzman.
struct Professional: Identifiable, Hashable {
    var id: String
    var name: String
    var role: ProfessionalRole
    var profession: String?
    var company: String?
    var tcNo: String?
    var odaSicilNo: String?
    var buroTescilNo: String?
    var phone: String?
    var email: String?
    var address: String?
    var notes: String?

    init(id: String, data: [String: Any]) {
        self.id = id
        name = field(data, "name") ?? "Uzman"
        role = (data["role"] as? String).flatMap(ProfessionalRole.init(rawValue:)) ?? .diger
        profession = field(data, "profession")
        company = field(data, "company")
        tcNo = field(data, "tcNo")
        odaSicilNo = field(data, "odaSicilNo")
        buroTescilNo = field(data, "buroTescilNo")
        phone = field(data, "phone")
        email = field(data, "email")
        address = field(data, "address")
        notes = field(data, "notes")
    }

    /// Boş yeni kayıt (formda id boşsa oluşturulur).
    static func empty() -> Professional { Professional(id: "", data: [:]) }

    /// Rol etiketi ile meslek aynı değilse ikisi birlikte gösterilir.
    var subtitle: String {
        var parts = [role.label]
        if let profession, profession != role.label { parts.append(profession) }
        if let company { parts.append(company) }
        return parts.joined(separator: " · ")
    }

    /// Firestore'a yazılan alanlar (web: Professional tipi ile aynı).
    var editableFields: [String: Any?] {
        func clean(_ v: String?) -> String? {
            let t = v?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : String(t.prefix(500))
        }
        return [
            "name": clean(name), "role": role.rawValue, "profession": clean(profession),
            "company": clean(company), "tcNo": clean(tcNo), "odaSicilNo": clean(odaSicilNo),
            "buroTescilNo": clean(buroTescilNo), "phone": clean(phone), "email": clean(email),
            "address": clean(address), "notes": clean(notes),
        ]
    }
}

/// offices/{id}/mevzuat/{id} — yöneticinin web'den Drive'a yüklediği PDF.
struct MevzuatDoc: Identifiable {
    enum Kind: String { case mevzuat = "MEVZUAT", planNotu = "PLAN_NOTU" }
    let id: String
    let kind: Kind
    let title: String
    let category: String?
    let fileId: String?
    let previewUrl: String?
    let webViewLink: String?
    let fileUrl: String?
    let createdAt: String
    let byName: String?

    init(id: String, data: [String: Any]) {
        self.id = id
        kind = (data["kind"] as? String).flatMap(Kind.init(rawValue:)) ?? .mevzuat
        title = field(data, "title") ?? "Belge"
        category = field(data, "category")
        fileId = field(data, "fileId")
        previewUrl = field(data, "previewUrl")
        webViewLink = field(data, "webViewLink")
        fileUrl = field(data, "fileUrl")
        createdAt = field(data, "createdAt") ?? ""
        byName = field(data, "byName")
    }

    /// Açılacak adres: Drive önizleme > Drive görüntüleme > eski Storage bağlantısı.
    /// Yalnızca https kabul edilir.
    var openURL: URL? {
        let candidates = [
            fileId.map { "https://drive.google.com/file/d/\($0)/view" },
            webViewLink, previewUrl, fileUrl,
        ]
        for case let text? in candidates {
            if let url = URL(string: text), url.scheme == "https" { return url }
        }
        return nil
    }
}

/// offices/{id}/docTemplates/{id} — dilekçe/belge şablonu (HTML gövde, [ALAN] işaretli).
struct DocTemplate: Identifiable {
    let id: String
    let title: String
    let description: String?
    let body: String
    let isTaahhutname: Bool

    init(id: String, data: [String: Any]) {
        self.id = id
        title = field(data, "title") ?? "Şablon"
        description = field(data, "description")
        body = data["body"] as? String ?? ""
        isTaahhutname = field(data, "sourceDriveFileId") != nil
    }
}

/// Proje formunda düzenlenen bilgi alanları (web: ProjectForm ile aynı).
struct ProjectDraft {
    var name = ""
    var clientId = ""
    var landOwnerId = ""
    var contractorId = ""
    var province = ""
    var district = ""
    var neighborhood = ""
    var ada = ""
    var parsel = ""
    var pafta = ""
    var address = ""
    var notes = ""
    var priority: Priority? = .medium
    var serviceTypeIds: Set<String> = []

    init() {}

    init(project: Project) {
        name = project.name
        clientId = project.clientId ?? ""
        landOwnerId = project.landOwnerId ?? ""
        contractorId = project.contractorId ?? ""
        province = project.province ?? ""
        district = project.district ?? ""
        neighborhood = project.neighborhood ?? ""
        ada = project.ada ?? ""
        parsel = project.parsel ?? ""
        pafta = project.pafta ?? ""
        address = project.address ?? ""
        notes = project.notes ?? ""
        priority = project.priority
    }

    /// Sunucuya gidecek alanlar (boş metin = alanı temizle).
    var payload: [String: Any] {
        func clean(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
        return [
            "name": clean(name), "clientId": clientId, "landOwnerId": landOwnerId, "contractorId": contractorId,
            "province": clean(province), "district": clean(district), "neighborhood": clean(neighborhood),
            "ada": clean(ada), "parsel": clean(parsel), "pafta": clean(pafta),
            "address": clean(address), "notes": clean(notes),
            "priority": priority?.rawValue ?? "",
        ]
    }
}

/// offices/{id}/todos/{id} — kişisel yapılacaklar (web: Panel → Yapılacak İşler).
struct TodoItem: Identifiable, Hashable {
    let id: String
    let text: String
    let done: Bool
    let createdAt: String

    init(id: String, data: [String: Any]) {
        self.id = id
        text = field(data, "text") ?? ""
        done = data["done"] as? Bool ?? false
        createdAt = field(data, "createdAt") ?? ""
    }
}

/// offices/{id}/activity/{id} — ekibin son hareketleri.
struct OfficeActivity: Identifiable {
    let id: String
    let projectId: String?
    let projectName: String?
    let text: String
    let byName: String
    let at: String

    init(id: String, data: [String: Any]) {
        self.id = id
        projectId = field(data, "projectId")
        projectName = field(data, "projectName")
        text = field(data, "text") ?? ""
        byName = field(data, "byName") ?? ""
        at = field(data, "at") ?? ""
    }
}

/// İnşaat/mimarlık terimi (web: terms.ts → Resources/terms.json).
struct ConstructionTerm: Decodable {
    let term: String
    let def: String

    static let all: [ConstructionTerm] = {
        guard let url = Bundle.main.url(forResource: "terms", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([ConstructionTerm].self, from: data) else { return [] }
        return list
    }()
}

/// Ana sayfa ve takvim için tarihli iş: hizmet hedef tarihi, evrak geçerliliği, vekaletname bitişi.
struct DatedItem: Identifiable {
    enum Kind { case serviceTarget, documentExpiry, poaExpiry }
    let id: String
    let kind: Kind
    let date: Date
    let dayKey: String
    let title: String
    let subtitle: String
    let projectId: String?
    let contactId: String?
}


enum LeaveKind: String, CaseIterable, Identifiable {
    case annual = "YILLIK"
    case report = "RAPOR"
    var id: String { rawValue }
    var label: String { self == .annual ? "Yıllık İzin" : "Sağlık Raporu" }
}

enum LeaveStatus: String {
    case pending = "BEKLIYOR"
    case approved = "ONAYLANDI"
    case rejected = "REDDEDILDI"

    var label: String {
        switch self {
        case .pending: return "Onay Bekliyor"
        case .approved: return "Onaylandı"
        case .rejected: return "Reddedildi"
        }
    }

    var color: Color {
        switch self {
        case .pending: return Brand.amber
        case .approved: return Brand.emerald
        case .rejected: return Brand.red
        }
    }
}

/// offices/{id}/leaveRequests/{id} (web: LeaveRequest).
struct LeaveRequest: Identifiable {
    static let defaultAnnualDays = 20

    let id: String
    let memberUid: String
    let memberName: String
    let kind: LeaveKind
    let startDate: String
    let endDate: String
    let days: Int
    let reason: String?
    let reportDiagnosis: String?
    let reportHospital: String?
    let reportDoctor: String?
    let reportFileUrl: String?
    let reportStoragePath: String?
    let status: LeaveStatus
    let decidedByName: String?
    let decisionNote: String?
    let createdAt: String

    init(id: String, data: [String: Any]) {
        self.id = id
        memberUid = field(data, "memberUid") ?? ""
        memberName = field(data, "memberName") ?? ""
        kind = LeaveKind(rawValue: field(data, "kind") ?? "") ?? .annual
        startDate = field(data, "startDate") ?? ""
        endDate = field(data, "endDate") ?? ""
        days = (data["days"] as? NSNumber)?.intValue ?? 1
        reason = field(data, "reason")
        reportDiagnosis = field(data, "reportDiagnosis")
        reportHospital = field(data, "reportHospital")
        reportDoctor = field(data, "reportDoctor")
        reportFileUrl = field(data, "reportFileUrl")
        reportStoragePath = field(data, "reportStoragePath")
        status = LeaveStatus(rawValue: field(data, "status") ?? "") ?? .pending
        decidedByName = field(data, "decidedByName")
        decisionNote = field(data, "decisionNote")
        createdAt = field(data, "createdAt") ?? ""
    }

    /// Başlangıç ve bitiş dahil gün sayısı (web: leaveDaysBetween).
    static func daysBetween(_ start: Date, _ end: Date) -> Int {
        let calendar = Calendar.current
        let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
        return max(1, diff + 1)
    }
}

/// offices/{id}/invites/{email} — bekleyen çalışan daveti.
struct PendingInvite: Identifiable {
    let id: String
    let email: String
    let role: String
    let displayName: String?
    let createdAt: String

    init(id: String, data: [String: Any]) {
        self.id = id
        email = field(data, "email") ?? id
        role = field(data, "role") ?? "STAFF"
        displayName = field(data, "displayName")
        createdAt = field(data, "createdAt") ?? ""
    }
}

/// Rol etiketi (web: MEMBER_ROLE_LABELS).
func memberRoleLabel(_ role: String) -> String {
    switch role {
    case "ADMIN": return "Yönetici"
    case "STAJYER": return "Stajyer"
    default: return "Çalışan"
    }
}

// MARK: - Ofis sohbeti

/// offices/{id}/chat/{id} — web: ChatMessage.
struct ChatMessage: Identifiable, Equatable {
    enum FileKind: String { case image, pdf, file }
    let id: String
    let fromUid: String
    let fromName: String
    let text: String?
    let fileUrl: String?
    let fileName: String?
    let fileKind: FileKind?
    let storagePath: String?
    let at: String

    init(id: String, data: [String: Any]) {
        self.id = id
        fromUid = field(data, "fromUid") ?? ""
        fromName = field(data, "fromName") ?? "Üye"
        text = field(data, "text")
        fileUrl = field(data, "fileUrl")
        fileName = field(data, "fileName")
        fileKind = (data["fileKind"] as? String).flatMap(FileKind.init(rawValue:))
        storagePath = field(data, "storagePath")
        at = field(data, "at") ?? ""
    }

    var date: Date? { ISO8601DateFormatter.webStyle.date(from: at) ?? ISO8601DateFormatter().date(from: at) }
    var url: URL? { fileUrl.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
}

enum ChatReportReason: String, CaseIterable, Identifiable {
    case inappropriate = "UYGUNSUZ", harassment = "TACIZ", spam = "SPAM", other = "DIGER"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .inappropriate: return "Uygunsuz içerik"
        case .harassment: return "Taciz / zorbalık"
        case .spam: return "Spam"
        case .other: return "Diğer"
        }
    }
}

/// offices/{id}/chatReports/{id} — yalnızca yönetici okur.
struct ChatReport: Identifiable {
    let id: String
    let reason: ChatReportReason
    let note: String?
    let reporterName: String
    let reportedName: String
    let messageId: String?
    let messageText: String?
    let messageFileName: String?
    let isOpen: Bool
    let createdAt: String

    init(id: String, data: [String: Any]) {
        self.id = id
        reason = (data["reason"] as? String).flatMap(ChatReportReason.init(rawValue:)) ?? .other
        note = field(data, "note")
        reporterName = field(data, "reporterName") ?? "Üye"
        reportedName = field(data, "reportedName") ?? "Üye"
        messageId = field(data, "messageId")
        messageText = field(data, "messageText")
        messageFileName = field(data, "messageFileName")
        isOpen = (data["status"] as? String) != "RESOLVED"
        createdAt = field(data, "createdAt") ?? ""
    }
}

/// offices/{id}/officeDocuments/{id} — ofisin kendi evrakı (vergi levhası,
/// oda kayıtları, yetki belgeleri…). Üyeler görür; yönetici ekler/siler.
struct OfficeDocument: Identifiable, Hashable {
    enum Category: String, CaseIterable, Identifiable {
        case vergi = "VERGI"
        case ticaretOdasi = "TICARET_ODASI"
        case meslekOdasi = "MESLEK_ODASI"
        case yetki = "YETKI"
        case imza = "IMZA"
        case sgk = "SGK"
        case sigorta = "SIGORTA"
        case sozlesme = "SOZLESME"
        case diger = "DIGER"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .vergi: return "Vergi levhası"
            case .ticaretOdasi: return "Ticaret odası / sicil"
            case .meslekOdasi: return "Meslek odası"
            case .yetki: return "Yetki belgeleri"
            case .imza: return "İmza sirküleri"
            case .sgk: return "SGK"
            case .sigorta: return "Sigorta"
            case .sozlesme: return "Sözleşmeler"
            case .diger: return "Diğer"
            }
        }
    }

    let id: String
    let name: String
    let category: Category
    let storagePath: String
    let contentType: String?
    let expiryDate: String?
    let note: String?
    let byName: String?

    init(id: String, data: [String: Any]) {
        self.id = id
        name = field(data, "name") ?? "Evrak"
        category = Category(rawValue: field(data, "category") ?? "") ?? .diger
        storagePath = field(data, "storagePath") ?? ""
        contentType = field(data, "contentType")
        expiryDate = field(data, "expiryDate")
        note = field(data, "note")
        byName = field(data, "byName")
    }

    var daysLeft: Int? { DateText.daysUntil(expiryDate ?? "") }
}
