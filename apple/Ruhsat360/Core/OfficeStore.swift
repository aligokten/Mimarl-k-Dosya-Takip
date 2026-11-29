import Foundation
import Observation
import FirebaseFirestore
import FirebaseFunctions

/// Ofisin projelerini, hizmet türlerini ve kişilerini Firestore'dan anlık
/// dinler. Web panelinde yapılan değişiklikler burada hemen görünür.
@MainActor
@Observable
final class OfficeStore {
    private(set) var officeId: String?
    private(set) var projects: [Project] = []
    private(set) var serviceTypes: [String: ServiceType] = [:]
    private(set) var contacts: [String: Contact] = [:]
    private(set) var projectsLoaded = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var listeners: [ListenerRegistration] = []

    func start(officeId: String) {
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
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        officeId = nil
        projects = []
        serviceTypes = [:]
        contacts = [:]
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
