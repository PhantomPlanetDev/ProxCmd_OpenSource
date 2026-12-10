import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct SessionDeletionTests {
    @Test func persistedSessionRequiresConfirmationAndCancelPreservesBytes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResearchSessionStore(rootURL: root)
        let session = try store.create(name: "Research")
        let file = root.appending(path: session.id.uuidString + "/session.json")
        let original = try Data(contentsOf: file)
        let deletion = SessionDeletion(store: store)
        #expect(try deletion.confirm() == nil)
        try deletion.request(session)
        #expect(deletion.pending?.name == "Research")
        #expect(try Data(contentsOf: file) == original)
        deletion.cancel()
        #expect(try deletion.confirm() == nil)
        #expect(try Data(contentsOf: file) == original)
        #expect(try store.load() == [session])
    }

    @Test func confirmedDeletePersistsAndPreservesReferencesExportsAndOtherSessions() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResearchSessionStore(rootURL: root.appending(path: "Sessions"))
        var session = try store.create(name: "Delete me")
        let other = try store.create(name: "Keep me")
        var evidence: [URL: Data] = [:]
        for kind in [ResearchReferenceKind.card, .capture, .dump, .key] {
            let file = root.appending(path: kind.rawValue + ".json")
            let data = Data(("preserved " + kind.rawValue).utf8)
            try data.write(to: file)
            evidence[file] = data
            session.references.append(ResearchReference(id: UUID(), kind: kind, resourceID: file.path,
                                                       label: kind.rawValue, linkedAt: .now))
        }
        try store.save(session)
        let export = root.appending(path: "external-export.json")
        try store.export(session, to: export)
        evidence[export] = try Data(contentsOf: export)
        let extra = store.rootURL.appending(path: session.id.uuidString + "/unowned-evidence.bin")
        try Data([1, 2, 3]).write(to: extra)
        evidence[extra] = Data([1, 2, 3])
        let deletion = SessionDeletion(store: store)
        try deletion.request(session)
        #expect(try deletion.confirm() == session.id)
        #expect(deletion.pending == nil)
        #expect(try ResearchSessionStore(rootURL: store.rootURL).load() == [other])
        for (file, data) in evidence { #expect(try Data(contentsOf: file) == data) }
    }

    @Test func emptyMissingAndRedirectedSessionsCannotBeDeleted() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResearchSessionStore(rootURL: root.appending(path: "Sessions"))
        let deletion = SessionDeletion(store: store)
        try deletion.request(nil)
        #expect(deletion.pending == nil)
        #expect(try deletion.confirm() == nil)
        let session = try store.create(name: "Keep")
        try deletion.request(session)
        let folder = store.rootURL.appending(path: session.id.uuidString)
        let relocated = root.appending(path: "external")
        try FileManager.default.moveItem(at: folder, to: relocated)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: relocated)
        #expect(throws: ResearchSessionError.self) { try deletion.confirm() }
        #expect(FileManager.default.fileExists(atPath: relocated.appending(path: "session.json").path))
        try FileManager.default.removeItem(at: folder)
        #expect(throws: ResearchSessionError.self) { try deletion.request(session) }
        #expect(deletion.pending == nil)
    }

    @Test func removedAdvancedDestinationIsIgnoredWithoutChangingStoredPreferences() throws {
        let suite = "SessionSidebar." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = try JSONSerialization.data(withJSONObject: ["order": ["sessions", "advanced", "keys", "home"], "hidden": ["advanced"]])
        defaults.set(data, forKey: "sidebarPreferences")
        let preferences = AppPreferences(defaults: defaults)
        #expect(AppSection(rawValue: "advanced") == nil)
        #expect(preferences.sidebarOrder.filter { $0 != .securityTools }.prefix(3) == [.sessions, .keys, .home])
        #expect(!preferences.visibleSections.contains(.analyze))
        #expect(preferences.visibleSections.contains(.keys))
        #expect(defaults.data(forKey: "sidebarPreferences") == data)
    }
}
