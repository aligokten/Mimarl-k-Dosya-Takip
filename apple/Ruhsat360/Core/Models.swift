import Foundation

/// Firestore: offices/{officeId}
struct Office: Equatable {
    let id: String
    let name: String
    let plan: String?
    let accessStatus: String?
    let subscriptionStatus: String?
    let ownerUid: String?
    let accessUntil: String?
    let maxMembers: Int

    init(id: String, data: [String: Any]) {
        self.id = id
        ownerUid = data["ownerUid"] as? String
        accessUntil = data["accessUntil"] as? String
        maxMembers = (data["maxMembers"] as? NSNumber)?.intValue ?? 10
        name = data["name"] as? String ?? "Ofis"
        plan = data["plan"] as? String
        accessStatus = data["accessStatus"] as? String
        subscriptionStatus = data["subscriptionStatus"] as? String
    }

    /// Firestore kurallarındaki isOfficeActive() ile aynı mantık.
    var isActive: Bool {
        if isTrialExpired { return false }
        let access = accessStatus ?? ""
        return access.isEmpty
            || access == "ACTIVE" || access == "TRIAL"
            || subscriptionStatus == "ACTIVE" || subscriptionStatus == "TRIAL"
    }
}

extension Office {
    /// Deneme paketinin süresi doldu mu? (Kurallardaki trialExpired ile aynı:
    /// accessUntil gününün bitiminden sonra, UTC.)
    var isTrialExpired: Bool {
        guard plan == "TRIAL", let until = accessUntil else { return false }
        let parts = until.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2] + 1
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let end = calendar.date(from: components) else { return false }
        return Date() >= end
    }
}

/// Firestore: offices/{officeId}/members/{uid}
struct Member: Equatable {
    let uid: String
    let email: String
    let displayName: String
    let role: String
    var mustChangePassword: Bool
    var phone: String?
    var title: String?
    var annualLeaveQuota: Int?

    init(uid: String, data: [String: Any]) {
        self.uid = uid
        phone = data["phone"] as? String
        title = data["title"] as? String
        annualLeaveQuota = (data["annualLeaveQuota"] as? NSNumber)?.intValue
        email = data["email"] as? String ?? ""
        displayName = data["displayName"] as? String ?? (data["email"] as? String ?? "")
        role = data["role"] as? String ?? "STAFF"
        mustChangePassword = data["mustChangePassword"] as? Bool ?? false
    }

    /// Web panelindeki MEMBER_ROLE_LABELS ile aynı.
    var roleLabel: String {
        switch role {
        case "ADMIN": return "Yönetici"
        case "STAJYER": return "Stajyer"
        default: return "Çalışan"
        }
    }
}
