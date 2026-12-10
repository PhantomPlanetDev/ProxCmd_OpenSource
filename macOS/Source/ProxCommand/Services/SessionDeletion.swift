import Foundation
import Observation

@MainActor
@Observable
final class SessionDeletion {
    private(set) var pending: ResearchSession?
    private let store: ResearchSessionStore

    init(store: ResearchSessionStore? = nil) {
        self.store = store ?? ResearchSessionStore()
    }

    func request(_ session: ResearchSession?) throws {
        pending = nil
        guard let session else { return }
        guard let saved = try store.load().first(where: { $0.id == session.id }) else {
            throw ResearchSessionError.missingSession
        }
        pending = saved
    }

    func cancel() { pending = nil }

    @discardableResult
    func confirm() throws -> UUID? {
        guard let pending else { return nil }
        try store.delete(id: pending.id)
        self.pending = nil
        return pending.id
    }
}
