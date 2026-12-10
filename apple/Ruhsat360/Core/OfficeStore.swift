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
    private(set) var leaveRequests: [LeaveRequest] = []
    private(set) var invites: [PendingInvite] = []
    private(set) var isAdmin = false
    @ObservationIgnored private var uid: String?
    @ObservationIgnored private var officeName = ""
    @ObservationIgnored private var widgetSyncTask: Task<Void, Never>?
    private(set) var activity: [OfficeActivity] = []
    private(set) var professionals: [Professional] = []
    private(set) var mevzuat: [MevzuatDoc] = []
    private(set) var officeDocuments: [OfficeDocument] = []
    private(set) var templates: [DocTemplate] = []
    private(set) var chat: [ChatMessage] = []
    private(set) var chatLoaded = false
    private(set) var blockedUids: Set<String> = []
    private(set) var chatReports: [ChatReport] = []
    private(set) var projectsLoaded = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var listeners: [ListenerRegistration] = []

    var unreadCount: Int { notifications.filter { !$0.read }.count }

    // MARK: - Ana ekran widget'ı

    /// Veri değiştikçe widget özetini yazar; art arda gelen anlık
    /// güncellemeler tek yazıma toplanır.
    private func scheduleWidgetSync() {
        widgetSyncTask?.cancel()
        widgetSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, self.officeId != nil else { return }
            WidgetSync.write(self.widgetSnapshot())
        }
    }

    func widgetSnapshot() -> WidgetSnapshot {
        let notices = notifications.prefix(6).map { item in
            WidgetSnapshot.Notice(
                id: item.id,
                title: item.projectName ?? item.title,
                text: item.text,
                at: DateText.parse(item.at),
                read: item.read
            )
        }
        // Devam eden hizmet hedefleri + 60 gün içinde biten evrak/vekaletnameler
        // (ana sayfadaki "Yaklaşan İşler" ve "Süresi Yaklaşanlar").
        let dues = datedItems
            .filter { $0.kind == .serviceTarget || (DateText.daysUntil($0.dayKey) ?? 999) <= 60 }
            .prefix(10)
            .map { item in
                WidgetSnapshot.Due(
                    id: item.id,
                    kind: {
                        switch item.kind {
                        case .serviceTarget: return .serviceTarget
                        case .documentExpiry: return .documentExpiry
                        case .poaExpiry: return .poaExpiry
                        }
                    }(),
                    title: item.title,
                    subtitle: item.subtitle,
                    projectId: item.projectId,
                    dayKey: item.dayKey
                )
            }
        let open = todos.filter { !$0.done }
        return WidgetSnapshot(
            signedIn: true,
            officeId: officeId,
            officeName: officeName,
            updatedAt: Date(),
            unreadCount: unreadCount,
            notices: Array(notices),
            dues: Array(dues),
            openTodoCount: open.count,
            todos: open.prefix(5).map(\.text)
        )
    }

    func start(officeId: String, uid: String, isAdmin: Bool = false, officeName: String = "") {
        guard self.officeId != officeId else { return }
        stop(clearWidget: false)
        self.officeId = officeId
        self.officeName = officeName
        self.uid = uid
        self.isAdmin = isAdmin

        let office = Firestore.firestore().collection("offices").document(officeId)

        listeners.append(office.collection("projects").addSnapshotListener { [weak self] snapshot, error in
            let items = snapshot?.documents
                .map { Project(id: $0.documentID, data: $0.data()) }
                .sorted { $0.updatedAt > $1.updatedAt }
            let message = error.map { "Projeler yüklenemedi: \($0.localizedDescription)" }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                if let items { self.projects = items }
                self.scheduleWidgetSync()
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
                self.scheduleWidgetSync()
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
                    self.scheduleWidgetSync()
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
                self.scheduleWidgetSync()
            }
        })

        startTeamListeners(office: office, officeId: officeId)
        startHomeListeners(office: office, officeId: officeId, uid: uid)
        startTeamAdminListeners(office: office, officeId: officeId, uid: uid, isAdmin: isAdmin)
    }

    /// İzin talepleri: yönetici tümünü, diğerleri yalnızca kendininkini görür
    /// (kurallar da böyle); davetleri yalnızca yönetici görür.
    private func startTeamAdminListeners(office: DocumentReference, officeId: String, uid: String, isAdmin: Bool) {
        let leaveQuery: Query = isAdmin
            ? office.collection("leaveRequests")
            : office.collection("leaveRequests").whereField("memberUid", isEqualTo: uid)
        listeners.append(leaveQuery.addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { LeaveRequest(id: $0.documentID, data: $0.data()) }
                .sorted { $0.createdAt > $1.createdAt }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.leaveRequests = list
            }
        })
        guard isAdmin else { return }
        listeners.append(office.collection("invites").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { PendingInvite(id: $0.documentID, data: $0.data()) }
                .sorted { $0.createdAt > $1.createdAt }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.invites = list
            }
        })
    }

    private func startHomeListeners(office: DocumentReference, officeId: String, uid: String) {
        listeners.append(office.collection("todos").whereField("uid", isEqualTo: uid).addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { TodoItem(id: $0.documentID, data: $0.data()) }
                .sorted { $0.createdAt > $1.createdAt }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.todos = list
                self.scheduleWidgetSync()
            }
        })
        listeners.append(office.collection("activity").order(by: "at", descending: true).limit(to: 30)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let list = docs.map { OfficeActivity(id: $0.documentID, data: $0.data()) }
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
        listeners.append(office.collection("chat").order(by: "at", descending: true).limit(to: 100)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let list = docs.map { ChatMessage(id: $0.documentID, data: $0.data()) }.reversed()
                Task { @MainActor in
                    guard let self, self.officeId == officeId else { return }
                    self.chat = Array(list)
                    self.chatLoaded = true
                }
            })
        if let uid {
            listeners.append(office.collection("chatPrefs").document(uid).addSnapshotListener { [weak self] snapshot, _ in
                let blocked = Set(snapshot?.data()?["blockedUids"] as? [String] ?? [])
                Task { @MainActor in
                    guard let self, self.officeId == officeId else { return }
                    self.blockedUids = blocked
                }
            })
        }
        if isAdmin {
            listeners.append(office.collection("chatReports").addSnapshotListener { [weak self] snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let list = docs.map { ChatReport(id: $0.documentID, data: $0.data()) }
                    .sorted { $0.createdAt > $1.createdAt }
                Task { @MainActor in
                    guard let self, self.officeId == officeId else { return }
                    self.chatReports = list
                }
            })
        }
        listeners.append(office.collection("officeDocuments").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { OfficeDocument(id: $0.documentID, data: $0.data()) }
                .sorted {
                    let a = OfficeDocument.Category.allCases.firstIndex(of: $0.category) ?? 0
                    let b = OfficeDocument.Category.allCases.firstIndex(of: $1.category) ?? 0
                    return a != b ? a < b : $0.name.localizedCompare($1.name) == .orderedAscending
                }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.officeDocuments = list
            }
        })
        listeners.append(office.collection("mevzuat").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { MevzuatDoc(id: $0.documentID, data: $0.data()) }
                .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.mevzuat = list
            }
        })
        listeners.append(office.collection("docTemplates").addSnapshotListener { [weak self] snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let list = docs.map { DocTemplate(id: $0.documentID, data: $0.data()) }
                .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
            Task { @MainActor in
                guard let self, self.officeId == officeId else { return }
                self.templates = list
            }
        })
    }

    func stop(clearWidget: Bool = true) {
        listeners.forEach { $0.remove() }
        listeners = []
        widgetSyncTask?.cancel()
        widgetSyncTask = nil
        officeName = ""
        // Çıkışta ya da ofis pasifleşince widget eski veriyi göstermesin.
        if clearWidget { WidgetSync.signOut() }
        officeId = nil
        projects = []
        serviceTypes = [:]
        contacts = [:]
        notifications = []
        members = []
        professionals = []
        mevzuat = []
        officeDocuments = []
        templates = []
        chat = []
        chatLoaded = false
        blockedUids = []
        chatReports = []
        todos = []
        activity = []
        leaveRequests = []
        invites = []
        isAdmin = false
        uid = nil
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

    // MARK: - Uzmanlar (web gibi doğrudan; kurallar ofis üyelerine açık)

    @discardableResult
    func saveProfessional(_ professional: Professional) async throws -> String {
        guard let officeRef else { throw SignInError("Ofis bulunamadı.") }
        let fields = professional.editableFields
        guard fields["name"] as? String != nil else { throw SignInError("Ad Soyad gerekli.") }
        let collection = officeRef.collection("professionals")
        do {
            if professional.id.isEmpty {
                var data: [String: Any] = fields.compactMapValues { $0 }
                data["createdAt"] = ISO8601DateFormatter.webStyle.string(from: Date())
                let ref = collection.document(UUID().uuidString.lowercased())
                try await ref.setData(data)
                return ref.documentID
            } else {
                let data: [String: Any] = fields.mapValues { $0 ?? FieldValue.delete() }
                try await collection.document(professional.id).updateData(data)
                return professional.id
            }
        } catch {
            throw SignInError("Uzman kaydedilemedi: \(error.localizedDescription)")
        }
    }

    func deleteProfessional(id: String) async throws {
        guard let officeRef else { throw SignInError("Ofis bulunamadı.") }
        do {
            try await officeRef.collection("professionals").document(id).delete()
        } catch {
            throw SignInError("Uzman silinemedi: \(error.localizedDescription)")
        }
    }

    // MARK: - Ofis sohbeti

    var myUid: String? { uid }

    func sendChat(text: String, senderName: String) async throws {
        guard let officeRef, let uid else { throw SignInError("Ofis bulunamadı.") }
        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !value.isEmpty else { return }
        do {
            try await officeRef.collection("chat").addDocument(data: [
                "fromUid": uid,
                "fromName": String(senderName.prefix(120)),
                "text": value,
                "at": ISO8601DateFormatter.webStyle.string(from: Date()),
                "ts": FieldValue.serverTimestamp(),
            ])
        } catch {
            throw SignInError("Mesaj gönderilemedi: \(error.localizedDescription)")
        }
    }

    func sendChatFile(data: Data, fileName: String, contentType: String, senderName: String) async throws {
        guard let officeId, let officeRef, let uid else { throw SignInError("Ofis bulunamadı.") }
        guard data.count < Self.maxDocumentBytes else { throw SignInError("Dosya 25 MB'tan büyük olamaz.") }
        let safeName = String(fileName.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_").prefix(200))
        let path = "offices/\(officeId)/chat/\(UUID().uuidString.lowercased())-\(safeName)"
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        metadata.customMetadata = ["uid": uid]
        let ref = Storage.storage().reference(withPath: path)
        do {
            _ = try await ref.putDataAsync(data, metadata: metadata)
            let url = try await ref.downloadURL()
            let kind = contentType.hasPrefix("image/") ? "image" : (contentType == "application/pdf" ? "pdf" : "file")
            try await officeRef.collection("chat").addDocument(data: [
                "fromUid": uid,
                "fromName": String(senderName.prefix(120)),
                "fileUrl": url.absoluteString,
                "fileName": String(fileName.prefix(300)),
                "fileKind": kind,
                "storagePath": path,
                "at": ISO8601DateFormatter.webStyle.string(from: Date()),
                "ts": FieldValue.serverTimestamp(),
            ])
        } catch {
            throw SignInError("Dosya gönderilemedi: \(error.localizedDescription)")
        }
    }

    /// Kendi mesajını gönderen, her mesajı yönetici siler.
    func deleteChatMessage(_ message: ChatMessage) async throws {
        guard let officeRef else { throw SignInError("Ofis bulunamadı.") }
        do {
            if let path = message.storagePath {
                try? await Storage.storage().reference(withPath: path).delete()
            }
            try await officeRef.collection("chat").document(message.id).delete()
        } catch {
            throw SignInError("Mesaj silinemedi: \(error.localizedDescription)")
        }
    }

    func setBlocked(_ otherUid: String, blocked: Bool) async throws {
        guard let officeRef, let uid else { throw SignInError("Ofis bulunamadı.") }
        var list = blockedUids
        if blocked { list.insert(otherUid) } else { list.remove(otherUid) }
        do {
            try await officeRef.collection("chatPrefs").document(uid).setData([
                "blockedUids": Array(list).sorted(),
                "updatedAt": ISO8601DateFormatter.webStyle.string(from: Date()),
            ])
            blockedUids = list
        } catch {
            throw SignInError("Engelleme kaydedilemedi: \(error.localizedDescription)")
        }
    }

    func reportChatMessage(_ message: ChatMessage, reason: ChatReportReason, note: String) async throws {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        do {
            _ = try await functions.httpsCallable("reportChatMessage").call([
                "officeId": officeId,
                "messageId": message.id,
                "reason": reason.rawValue,
                "note": note,
            ])
        } catch {
            throw Self.readable(error, fallback: "Şikayet gönderilemedi.")
        }
    }

    func resolveChatReport(_ report: ChatReport, deleteMessage: Bool) async throws {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        do {
            _ = try await functions.httpsCallable("resolveChatReport").call([
                "officeId": officeId,
                "reportId": report.id,
                "action": deleteMessage ? "deleteMessage" : "dismiss",
            ])
        } catch {
            throw Self.readable(error, fallback: "Şikayet sonuçlandırılamadı.")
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

    // MARK: - İzin (web: createLeaveRequest / decideLeaveRequest ile aynı)

    private var officeRef: DocumentReference? {
        officeId.map { Firestore.firestore().collection("offices").document($0) }
    }

    /// Yıllık izin bakiyesi: yalnızca onaylanmış, o yıla ait yıllık izinler sayılır.
    func leaveBalance(memberUid: String, quota: Int, year: Int = Calendar.current.component(.year, from: Date())) -> (used: Int, remaining: Int) {
        let used = leaveRequests
            .filter { $0.memberUid == memberUid && $0.kind == .annual && $0.status == .approved && $0.startDate.hasPrefix(String(year)) }
            .reduce(0) { $0 + $1.days }
        return (used, quota - used)
    }

    private func notify(_ forUid: String, text: String, byName: String, leaveRequestId: String? = nil) async {
        guard let officeRef, let uid else { return }
        var data: [String: Any] = [
            "forUid": forUid, "text": text, "byName": byName, "byUid": uid,
            "read": false, "at": ISO8601DateFormatter.webStyle.string(from: Date()), "kind": "IZIN",
        ]
        if let leaveRequestId { data["leaveRequestId"] = leaveRequestId }
        try? await officeRef.collection("notifications").addDocument(data: data)
    }

    /// Sağlık raporu taramasını talep edenin klasörüne yükler; yol döner.
    func uploadLeaveReport(data: Data, fileExtension: String, contentType: String) async throws -> String {
        guard let officeId, let uid else { throw SignInError("Ofis bulunamadı.") }
        guard data.count < Self.maxDocumentBytes else { throw SignInError("Dosya 25 MB'tan büyük olamaz.") }
        let path = "offices/\(officeId)/leave/\(uid)/\(UUID().uuidString.lowercased()).\(fileExtension.lowercased())"
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        do {
            _ = try await Storage.storage().reference(withPath: path).putDataAsync(data, metadata: metadata)
        } catch {
            throw SignInError("Rapor yüklenemedi: \(error.localizedDescription)")
        }
        return path
    }

    struct LeaveDraft {
        var kind: LeaveKind = .annual
        var start = Date()
        var end = Date()
        var reason = ""
        var diagnosis = ""
        var hospital = ""
        var doctor = ""
        var reportPath: String?
    }

    func createLeaveRequest(_ draft: LeaveDraft, memberName: String) async throws {
        guard let officeRef, let uid else { throw SignInError("Ofis bulunamadı.") }
        func clean(_ text: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let startKey = DateText.key(draft.start)
        let endKey = DateText.key(draft.end)
        var data: [String: Any] = [
            "memberUid": uid, "memberName": memberName, "kind": draft.kind.rawValue,
            "startDate": startKey, "endDate": endKey,
            "days": LeaveRequest.daysBetween(draft.start, draft.end),
            "status": LeaveStatus.pending.rawValue,
            "createdAt": ISO8601DateFormatter.webStyle.string(from: Date()),
        ]
        if draft.kind == .annual {
            if let reason = clean(draft.reason) { data["reason"] = reason }
        } else {
            if let value = clean(draft.diagnosis) { data["reportDiagnosis"] = value }
            if let value = clean(draft.hospital) { data["reportHospital"] = value }
            if let value = clean(draft.doctor) { data["reportDoctor"] = value }
            if let path = draft.reportPath { data["reportStoragePath"] = path }
        }
        do {
            try await officeRef.collection("leaveRequests").addDocument(data: data)
        } catch {
            throw SignInError("İzin talebi gönderilemedi: \(error.localizedDescription)")
        }
        let label = draft.kind == .annual ? "yıllık izin" : "sağlık raporu"
        for admin in members where admin.role == "ADMIN" && admin.id != uid {
            await notify(admin.id, text: "\(memberName), \(startKey) - \(endKey) tarihleri için \(label) talebi oluşturdu.", byName: memberName)
        }
    }

    func deleteLeaveRequest(_ request: LeaveRequest) async throws {
        try await officeRef?.collection("leaveRequests").document(request.id).delete()
    }

    func decideLeaveRequest(_ request: LeaveRequest, approve: Bool, note: String?, deciderName: String) async throws {
        guard let officeRef, let uid else { throw SignInError("Ofis bulunamadı.") }
        let status: LeaveStatus = approve ? .approved : .rejected
        var data: [String: Any] = [
            "status": status.rawValue, "decidedByUid": uid, "decidedByName": deciderName,
            "decidedAt": ISO8601DateFormatter.webStyle.string(from: Date()),
        ]
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedNote.isEmpty { data["decisionNote"] = trimmedNote }
        do {
            try await officeRef.collection("leaveRequests").document(request.id).updateData(data)
        } catch {
            throw SignInError("Karar kaydedilemedi: \(error.localizedDescription)")
        }
        let range = "\(request.startDate) - \(request.endDate)"
        await notify(
            request.memberUid,
            text: approve ? "\(range) tarihli izin talebiniz onaylandı." : "\(range) tarihli izin talebiniz reddedildi.\(trimmedNote.isEmpty ? "" : " Not: \(trimmedNote)")",
            byName: deciderName,
            leaveRequestId: request.id
        )
        if approve && request.kind == .annual {
            let quota = members.first { $0.id == request.memberUid }?.annualLeaveQuota ?? LeaveRequest.defaultAnnualDays
            let year = Int(request.startDate.prefix(4)) ?? Calendar.current.component(.year, from: Date())
            let remaining = quota - (leaveBalance(memberUid: request.memberUid, quota: quota, year: year).used + request.days)
            if remaining <= 0 {
                await notify(request.memberUid, text: "Yıllık izin hakkınız doldu (\(quota) günlük limitinizin tamamını kullandınız).", byName: deciderName, leaveRequestId: request.id)
            } else if remaining <= 3 {
                await notify(request.memberUid, text: "Yıllık izin hakkınız azalıyor: \(remaining) gün kaldı.", byName: deciderName, leaveRequestId: request.id)
            }
        }
    }

    // MARK: - Ekip (yönetici; kurallar da yöneticiye açar)

    func setRole(memberId: String, role: String) async throws {
        try await officeRef?.collection("members").document(memberId).updateData(["role": role])
    }

    func setLeaveQuota(memberId: String, quota: Int) async throws {
        try await officeRef?.collection("members").document(memberId).updateData(["annualLeaveQuota": quota])
    }

    func removeMember(_ memberId: String) async throws {
        try await officeRef?.collection("members").document(memberId).delete()
    }

    /// Sunucu geçici şifre üretir ve yalnızca bu yanıtta döndürür.
    func inviteEmployee(email: String, role: String, displayName: String) async throws -> String {
        guard let officeId else { throw SignInError("Ofis bulunamadı.") }
        do {
            let result = try await functions.httpsCallable("createEmployeeInvite").call([
                "officeId": officeId, "email": email, "role": role, "displayName": displayName,
            ])
            guard let data = result.data as? [String: Any], let password = data["tempPassword"] as? String else {
                throw SignInError("Davet oluşturulamadı.")
            }
            return password
        } catch let error as SignInError {
            throw error
        } catch {
            throw Self.readable(error, fallback: "Davet oluşturulamadı.")
        }
    }

    func deleteInvite(_ invite: PendingInvite) async throws {
        try await officeRef?.collection("invites").document(invite.id).delete()
        try? await Firestore.firestore().collection("employeeInvites").document(invite.id).delete()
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
        contentType: String,
        projectServiceId: String? = nil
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
            var payload: [String: Any] = [
                "officeId": officeId,
                "projectId": projectId,
                "storagePath": path,
                "name": name,
                "contentType": contentType,
                "size": data.count,
            ]
            if let projectServiceId, !projectServiceId.isEmpty {
                payload["projectServiceId"] = projectServiceId
            }
            _ = try await functions.httpsCallable("addProjectDocument").call(payload)
        } catch {
            // Kayıt oluşturulamadıysa yetim dosya bırakma.
            try? await reference.delete()
            throw Self.readable(error, fallback: "Evrak projeye eklenemedi.")
        }
    }

    // MARK: - Ofis evrakı (yönetici)

    /// Ofis evrakını yükler: offices/{officeId}/officeDocuments/{benzersiz-ad}
    func uploadOfficeDocument(
        name: String,
        category: OfficeDocument.Category,
        expiryDate: String?,
        note: String?,
        data: Data,
        fileExtension: String,
        contentType: String
    ) async throws {
        guard let officeRef, let officeId, let uid else { throw SignInError("Ofis bulunamadı.") }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SignInError("Evrak adı boş olamaz.") }
        guard data.count < Self.maxDocumentBytes else { throw SignInError("Dosya 25 MB'tan büyük olamaz.") }
        let fileName = "\(UUID().uuidString.lowercased())-\(Self.slug(trimmed)).\(fileExtension.lowercased())"
        let path = "offices/\(officeId)/officeDocuments/\(fileName)"
        let reference = Storage.storage().reference(withPath: path)
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        do {
            _ = try await reference.putDataAsync(data, metadata: metadata)
        } catch {
            throw SignInError("Dosya yüklenemedi: \(error.localizedDescription)")
        }
        var record: [String: Any] = [
            "name": trimmed,
            "category": category.rawValue,
            "storagePath": path,
            "contentType": contentType,
            "size": data.count,
            "createdAt": ISO8601DateFormatter.webStyle.string(from: Date()),
            "byUid": uid,
            "byName": members.first { $0.id == uid }?.displayName ?? "",
        ]
        if let expiryDate, !expiryDate.isEmpty { record["expiryDate"] = expiryDate }
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty { record["note"] = note }
        do {
            try await officeRef.collection("officeDocuments").document(UUID().uuidString.lowercased()).setData(record)
        } catch {
            try? await reference.delete()
            throw SignInError("Evrak kaydedilemedi: \(error.localizedDescription)")
        }
    }

    func updateOfficeDocument(_ document: OfficeDocument, name: String, category: OfficeDocument.Category, expiryDate: String?, note: String?) async throws {
        guard let officeRef else { throw SignInError("Ofis bulunamadı.") }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SignInError("Evrak adı boş olamaz.") }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        do {
            try await officeRef.collection("officeDocuments").document(document.id).updateData([
                "name": trimmed,
                "category": category.rawValue,
                "expiryDate": (expiryDate?.isEmpty == false) ? (expiryDate! as Any) : (FieldValue.delete() as Any),
                "note": cleanNote.isEmpty ? (FieldValue.delete() as Any) : (cleanNote as Any),
                "updatedAt": ISO8601DateFormatter.webStyle.string(from: Date()),
            ])
        } catch {
            throw SignInError("Evrak kaydedilemedi: \(error.localizedDescription)")
        }
    }

    func deleteOfficeDocument(_ document: OfficeDocument) async throws {
        guard let officeRef else { throw SignInError("Ofis bulunamadı.") }
        do {
            try await officeRef.collection("officeDocuments").document(document.id).delete()
        } catch {
            throw SignInError("Evrak silinemedi: \(error.localizedDescription)")
        }
        try? await Storage.storage().reference(withPath: document.storagePath).delete()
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
           [.invalidArgument, .notFound, .permissionDenied, .failedPrecondition, .alreadyExists].contains(code) {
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
