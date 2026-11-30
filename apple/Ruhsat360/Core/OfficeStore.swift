import Foundation
import Observation
import FirebaseFirestore
import FirebaseFunctions
import FirebaseStorage

/// Ofisin projelerini, hizmet türlerini ve kişilerini Firestore'dan anlık
/// dinler. Web panelinde yapılan değişiklikler burada hemen görünür.
@MainActor
@Observable
final class OfficeStore {
    private(set) var officeId: String?
    private(set) var projects: [Project] = []
    private(set) var serviceTypes: [String: ServiceType] = [:]
    private(set) var contacts: [String: Contact] = [:]
    private(set) var notifications: [AppNotification] = []
    private(set) var members: [OfficeMember] = []
    private(set) var todos: [TodoItem] = []
    private(set) var activity: [ActivityItem] = []
    private(set) var professionals: [Professional] = []
    private(set) var projectsLoaded = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var listeners: [ListenerRegistration] = []

    var unreadCount: Int { notifications.filter { !$0.read }.count }

    func start(officeId: String, uid: String) {
        guard self.officeId != officeId else { return }
        stop()
        self.officeId = officeId

        let office = Firestore.firestore().collection("offices").document(officeId)

        listeners.append(office.collection("projects").addSnapshotListener { [weak self] snapshot, error in
            let items = snapshot?.documents
                .map { Project(id: $0.documentID, data: $0.data()) }
                .sorted { $0.updatedAt > $1.updatedAt }
            let message = error.map { "Projeler yüklenemedi: \($0.localizedDescription)" }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                if let items { self.projects = items }
                self.errorMessage = message
                self.projectsLoaded = true
            }
        })

        listeners.append(office.collection("serviceTypes").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let map = Dictionary(
                docs.map { ($0.documentID, ServiceType(id: $0.documentID, data: $0.data())) },
                uniquingKeysWith: { first, _ in first }
            )
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.serviceTypes = map
            }
        })

        // Kullanıcının bildirimleri (web ile aynı sorgu; sıralama istemcide).
        listeners.append(office.collection("notifications")
            .whereField("forUid", isEqualTo: uid)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let list = docs
                    .map { AppNotification(id: $0.documentID, data: $0.data()) }
                    .sorted { $0.at > $1.at }
                Task { @MainActor in
                    guard let self, self.officeId == officeId else { return }
                    self.notifications = list
                    PushManager.shared.setBadge(list.filter { !$0.read }.count)
                }
            })

        listeners.append(office.collection("contacts").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let map = Dictionary(
                docs.map { ($0.documentID, Contact(id: $0.documentID, data: $0.data())) },
                uniquingKeysWith: { first, _ in first }
            )
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.contacts = map
            }
        })

        startTeamListeners(office: office, officeId: officeId)
        startHomeListeners(office: office, officeId: officeId, uid: uid)
    }

    private func startHomeListeners(office: DocumentReference, officeId: String, uid: String) {
        listeners.append(office.collection("todos").whereField("uid", isEqualTo: uid).addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { TodoItem(id: $0.documentID, data: $0.data()) }
                .sorted { $0.createdAt > $1.createdAt }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.todos = list
            }
        })
        listeners.append(office.collection("activity").order(by: "at", descending: true).limit(to: 30)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let list = docs.map { ActivityItem(id: $0.documentID, data: $0.data()) }
                Task { @MainActor in
                    guard let self, self.officeId == officeId else { return }
                    self.activity = list
                }
            })
    }

    private func startTeamListeners(office: DocumentReference, officeId: String) {
        listeners.append(office.collection("members").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { OfficeMember(id: $0.documentID, data: $0.data()) }
                .sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.members = list
            }
        })
        listeners.append(office.collection("professionals").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { Professional(id: $0.documentID, data: $0.data()) }
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.professionals = list
            }
        })
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        officeId = nil
        projects = []
        serviceTypes = [:]
        contacts = [:]
        notifications = []
        members = []
        professionals = []
        todos = []
        activity = []
        projectsLoaded = false
        errorMessage = nil
    }

    func project(id: String?) -> Project? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    func contact(id: String?) -> Contact? {
        guard let id else { return nil }
        return contacts[id]
    }

    func percent(of project: Project) -> Int {
        project.percent(serviceTypes: serviceTypes)
    }

    func progress(of project: Project) -> (done: Int, total: Int) {
        project.progress(serviceTypes: serviceTypes)
    }

    // MARK: - Bildirimler (doğrudan Firestore; kurallar yalnızca sahibine izin verir)

    func markRead(_ notification: AppNotification) {
        guard let officeId, !notification.read else { return }
        Firestore.firestore()
            .collection("offices").document(officeId)
            .collection("notifications").document(notification.id)
            .updateData(["read": true])
    }

    func markAllRead() {
        guard let officeId else { return }
        let unread = notifications.filter { !$0.read }
        guard !unread.isEmpty else { return }
        let db = Firestore.firestore()
        let batch = db.batch()
        for item in unread {
            batch.updateData(["read": true], forDocument: db
                .collection("offices").document(officeId)
                .collection("notifications").document(item.id))
        }
        batch.commit()
    }

    /// Kişiler, Türkçe alfabetik sırada.
    var sortedContacts: [Contact] {
        let locale = Locale(identifier: "tr_TR")
        return contacts.values.sorted {
            $0.name.compare($1.name, options: [.caseInsensitive], range: nil, locale: locale) == .orderedAscending
        }
    }

    /// Kişinin müşteri, arsa sahibi veya müteahhit olarak geçtiği projeler.
    func projects(for contactId: String) -> [Project] {
        projects.filter {
            $0.clientId == contactId || $0.landOwnerId == contactId || $0.contractorId == contactId
        }
    }

    // MARK: - Kişi yazma (doğrudan Firestore)

    // Web panelinde de kişi kaydının yan etkisi yoktur (hareket/bildirim
    // üretmez); bu yüzden kurallar dahilinde doğrudan yazılır.

    /// Yeni kişi ekler ya da mevcut kişiyi günceller; kişinin kimliğini döner.
    @discardableResult
    func saveContact(_ contact: Contact) async throws -> String {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        let fields = contact.editableFields
        guard fields["name"] as? String != nil else {
            throw SignInError("Ad Soyad / Unvan gerekli.")
        }
        let collection = Firestore.firestore()
            .collection("offices").document(officeId)
            .collection("contacts")
        do {
            if contact.id.isEmpty {
                var data: [String: Any] = fields.compactMapValues { $0 }
                data["createdAt"] = ISO8601DateFormatter.webStyle.string(from: Date())
                let ref = collection.document(UUID().uuidString.lowercased())
                try await ref.setData(data)
                return ref.documentID
            } else {
                // Boşaltılan alanlar Firestore'dan silinir.
                let data: [String: Any] = fields.mapValues { $0 ?? FieldValue.delete() }
                try await collection.document(contact.id).updateData(data)
                return contact.id
            }
        } catch {
            throw SignInError("Kişi kaydedilemedi: \(error.localizedDescription)")
        }
    }

    // MARK: - Yazma (Cloud Functions)

    // Yazma işlemleri sunucuda yapılır; hareket kaydı, bildirim ve müşteri
    // takip kopyası web paneliyle aynı şekilde orada üretilir. Sonuç,
    // anlık dinleyiciler üzerinden ekrana yansır.

    private var functions: Functions { Functions.functions(region: "europe-west1") }

    func setStage(projectId: String, serviceId: String, stageId: String, done: Bool) async throws {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        do {
            _ = try await functions.httpsCallable("setProjectStage").call([
                "officeId": officeId,
                "projectId": projectId,
                "serviceId": serviceId,
                "stageId": stageId,
                "done": done,
            ])
        } catch {
            throw Self.readable(error, fallback: "Aşama güncellenemedi.")
        }
    }

    func addNote(projectId: String, text: String) async throws {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        do {
            _ = try await functions.httpsCallable("addProjectNote").call([
                "officeId": officeId,
                "projectId": projectId,
                "text": text,
            ])
        } catch {
            throw Self.readable(error, fallback: "Not eklenemedi.")
        }
    }

    // MARK: - Proje işlemleri (projectAction)

    /// Sunucudaki projectAction'ı çağırır; dönen veri (ör. yeni proje kimliği) döner.
    @discardableResult
    func projectAction(_ action: String, projectId: String? = nil, _ fields: [String: Any] = [:], fallback: String) async throws -> [String: Any] {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        var payload = fields
        payload["officeId"] = officeId
        payload["action"] = action
        if let projectId { payload["projectId"] = projectId }
        do {
            let result = try await functions.httpsCallable("projectAction").call(payload)
            return result.data as? [String: Any] ?? [:]
        } catch {
            throw Self.readable(error, fallback: fallback)
        }
    }

    func createProject(_ draft: ProjectDraft) async throws -> String {
        let result = try await projectAction(
            "create",
            ["project": draft.payload, "serviceTypeIds": Array(draft.serviceTypeIds)],
            fallback: "Proje oluşturulamadı."
        )
        guard let id = result["projectId"] as? String else { throw SignInError("Proje oluşturulamadı.") }
        return id
    }

    func updateProject(_ projectId: String, draft: ProjectDraft) async throws {
        try await projectAction("updateInfo", projectId: projectId, ["project": draft.payload], fallback: "Proje kaydedilemedi.")
    }

    // MARK: - Takip bağlantısı

    /// Panelin müşteri takip sayfası (web: #/takip/{token}).
    static func publicShareURL(token: String) -> URL? {
        URL(string: "https://panel.ruhsat360.com/#/takip/\(token)")
    }

    func setShare(projectId: String, enabled: Bool) async throws {
        try await projectAction("setShare", projectId: projectId, ["enabled": enabled], fallback: "Takip bağlantısı değiştirilemedi.")
    }

    // MARK: - Yapılacaklar (kişisel; kurallar yalnızca sahibine açar)

    private var todosCollection: CollectionReference? {
        officeId.map { Firestore.firestore().collection("offices").document($0).collection("todos") }
    }

    func addTodo(_ text: String, uid: String) async throws {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let todosCollection else { return }
        try await todosCollection.addDocument(data: [
            "uid": uid, "text": value, "done": false, "createdAt": ISO8601DateFormatter.webStyle.string(from: Date()),
        ])
    }

    func setTodo(_ todo: TodoItem, done: Bool) async throws {
        try await todosCollection?.document(todo.id).updateData(["done": done])
    }

    func updateTodo(_ todo: TodoItem, text: String) async throws {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        try await todosCollection?.document(todo.id).updateData(["text": value])
    }

    func deleteTodo(_ todo: TodoItem) async throws {
        try await todosCollection?.document(todo.id).delete()
    }

    // MARK: - Ana sayfa hesapları (web: Dashboard ile aynı)

    /// Devam eden hizmetlerin hedef tarihleri, evrak geçerlilikleri ve
    /// vekaletname bitişleri; tarihe göre sıralı.
    var datedItems: [DatedItem] {
        var items: [DatedItem] = []
        for project in projects {
            for service in project.services where service.status == .ongoing {
                guard let key = service.targetDate, let date = DateText.parse(key) else { continue }
                items.append(DatedItem(
                    id: "s-\(project.id)-\(service.id)", kind: .serviceTarget, date: date, dayKey: key,
                    title: project.name, subtitle: serviceTypes[service.serviceTypeId]?.name ?? "Hizmet",
                    projectId: project.id, contactId: nil
                ))
            }
            for document in project.documents {
                guard let key = document.expiryDate, let date = DateText.parse(key) else { continue }
                items.append(DatedItem(
                    id: "d-\(project.id)-\(document.id)", kind: .documentExpiry, date: date, dayKey: key,
                    title: document.name, subtitle: "\(project.name) · evrak geçerliliği",
                    projectId: project.id, contactId: nil
                ))
            }
        }
        for contact in contacts.values {
            guard let key = contact.poaExpiryDate, let date = DateText.parse(key) else { continue }
            items.append(DatedItem(
                id: "p-\(contact.id)", kind: .poaExpiry, date: date, dayKey: key,
                title: contact.name, subtitle: "Vekaletname bitişi",
                projectId: nil, contactId: contact.id
            ))
        }
        return items.sorted { $0.date < $1.date }
    }

    // MARK: - Evrak yükleme (Storage + Cloud Function)

    /// Evrak dosyası en fazla 25 MB (Storage kuralıyla aynı sınır).
    static let maxDocumentBytes = 25 * 1024 * 1024

    /// Dosyayı ofisin ortak alanına yükler ve projeye evrak olarak ekler:
    /// offices/{officeId}/projects/{projectId}/documents/{benzersiz-ad}
    func uploadDocument(
        projectId: String,
        name: String,
        data: Data,
        fileExtension: String,
        contentType: String
    ) async throws {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        guard data.count < Self.maxDocumentBytes else {
            throw SignInError("Dosya 25 MB'tan büyük olamaz.")
        }
        let fileName = "\(UUID().uuidString.lowercased())-\(Self.slug(name)).\(fileExtension.lowercased())"
        let path = "offices/\(officeId)/projects/\(projectId)/documents/\(fileName)"
        let reference = Storage.storage().reference(withPath: path)
        let metadata = StorageMetadata()
        metadata.contentType = contentType

        do {
            _ = try await reference.putDataAsync(data, metadata: metadata)
        } catch {
            throw SignInError("Dosya yüklenemedi: \(error.localizedDescription)")
        }

        do {
            _ = try await functions.httpsCallable("addProjectDocument").call([
                "officeId": officeId,
                "projectId": projectId,
                "storagePath": path,
                "name": name,
                "contentType": contentType,
                "size": data.count,
            ])
        } catch {
            // Kayıt oluşturulamadıysa yetim dosya bırakma.
            try? await reference.delete()
            throw Self.readable(error, fallback: "Evrak projeye eklenemedi.")
        }
    }

    /// Ofis ortak alanındaki evrakın indirme bağlantısını alır; istek
    /// Storage kurallarıyla (ofis üyeliği) yetkilendirilir.
    func downloadURL(storagePath: String) async throws -> URL {
        do {
            return try await Storage.storage().reference(withPath: storagePath).downloadURL()
        } catch {
            throw SignInError("Evrak açılamadı: \(error.localizedDescription)")
        }
    }

    /// Dosya adı için güvenli kısa ad: "Ruhsat Başvurusu" → "ruhsat-basvurusu"
    private static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .lowercased()
        let parts = folded.split { !$0.isLetter && !$0.isNumber }
        let joined = parts.joined(separator: "-")
        return joined.isEmpty ? "evrak" : String(joined.prefix(60))
    }

    /// Sunucunun Türkçe hata mesajını kullanıcıya iletir.
    private static func readable(_ error: Error, fallback: String) -> SignInError {
        let nsError = error as NSError
        if nsError.domain == FunctionsErrorDomain,
           let code = FunctionsErrorCode(rawValue: nsError.code),
           [.invalidArgument, .notFound, .permissionDenied, .failedPrecondition].contains(code) {
            return SignInError(nsError.localizedDescription)
        }
        if nsError.domain == FunctionsErrorDomain,
           FunctionsErrorCode(rawValue: nsError.code) == .unavailable {
            return SignInError("\(fallback) İnternet bağlantınızı kontrol edin.")
        }
        return SignInError(fallback)
    }
}

/// Bir projenin son hareketlerini (activities alt koleksiyonu) dinler.
@MainActor
@Observable
final class ActivityFeed {
    private(set) var items: [ActivityItem] = []
    @ObservationIgnored private var listener: ListenerRegistration?
    @ObservationIgnored private var key: String?

    func start(officeId: String, projectId: String) {
        let newKey = "\(officeId)/\(projectId)"
        guard key != newKey else { return }
        stop()
        key = newKey
        listener = Firestore.firestore()
            .collection("offices").document(officeId)
            .collection("projects").document(projectId)
            .collection("activities")
            .order(by: "at", descending: true)
            .limit(to: 30)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let list = docs.map { ActivityItem(id: $0.documentID, data: $0.data()) }
                Task { @MainActor in
                    guard let self, self.key == newKey else { return }
                    self.items = list
                }
            }
    }

    func stop() {
        listener?.remove()
        listener = nil
        key = nil
        items = []
    }
}

extension ISO8601DateFormatter {
    /// Web panelindeki new Date().toISOString() ile aynı biçim.
    static var webStyle: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}
