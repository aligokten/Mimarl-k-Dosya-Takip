import Foundation

/// Firestore: offices/{officeId}
struct Office: Equatable {
    let id: String
    let name: String
    let plan: String?
    let accessStatus: String?
    let subscriptionStatus: String?
    let ownerUid: String?

    init(id: String, data: [String: Any]) {
        self.id = id
        ownerUid = data["ownerUid"] as? String
        name = data["name"] as? String ?? "Ofis"
        plan = data["plan"] as? String
        accessStatus = data["accessStatus"] as? String
        subscriptionStatus = data["subscriptionStatus"] as? String
    }

    /// Firestore kurallarındaki isOfficeActive() ile aynı mantık.
    var isActive: Bool {
        let access = accessStatus ?? ""
        return access.isEmpty
            || access == "ACTIVE" || access == "TRIAL"
            || subscriptionStatus == "ACTIVE" || subscriptionStatus == "TRIAL"
    }
}

/// Firestore: offices/{officeId}/members/{uid}
struct Member: Equatable {
    let uid: String
    let email: String
    let displayName: String
    let role: String
    var mustChangePassword: Bool

    init(uid: String, data: [String: Any]) {
        self.uid = uid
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
