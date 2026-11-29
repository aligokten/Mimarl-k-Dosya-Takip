import Foundation
import Observation
import FirebaseFirestore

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
