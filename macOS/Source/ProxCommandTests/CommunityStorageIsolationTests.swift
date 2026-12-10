import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct CommunityStorageIsolationTests {
    @Test func identityAndKeychainServicesAreIndependent() {
        #expect(Bundle.main.bundleIdentifier == "dev.singhsoftware.proxcmd.community")
        #expect(Bundle.main.bundleIdentifier != "SinghSoftware.ProxCommand")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "ProxCmd_ Open Source")
        #expect(KeychainKeySecretStore().service == "dev.singhsoftware.proxcmd.community.keyvault")
        #expect(SecurityCheckHistoryStore.keychainService == "dev.singhsoftware.proxcmd.community.security-check-output")
        #expect(KeychainKeySecretStore().service != "com.proxcommand.keyvault")
        #expect(SecurityCheckHistoryStore.keychainService != "com.proxcommand.security-check-output")
        #expect((KeyVaultStore().secrets as? KeychainKeySecretStore)?.service == KeychainKeySecretStore.defaultService)
        #expect(CardLibraryStore().rootURL.path.contains("/Application Support/ProxCmdCommunity/"))
        #expect(!CardLibraryStore().rootURL.path.contains("/Application Support/ProxCmd/"))
    }

    @Test func preferencesAndRecentEndpointsStayInTheirOwnDomains() throws {
        let fullName = "IsolationFull." + UUID().uuidString
        let communityName = "IsolationCommunity." + UUID().uuidString
        let full = try #require(UserDefaults(suiteName: fullName))
        let community = try #require(UserDefaults(suiteName: communityName))
        defer {
            full.removePersistentDomain(forName: fullName)
            community.removePersistentDomain(forName: communityName)
        }
        full.set("Light", forKey: "appAppearance")
        full.set("Slim", forKey: "sidebarPresentation")
        full.set(true, forKey: "saveTerminalHistory")
        full.set("Full terminal", forKey: "completedTerminalOutput")
        full.set(["192.0.2.10"], forKey: "recentBWMWiFiHosts")

        let settings = AppPreferences(defaults: community)
        #expect(settings.appearance.rawValue != "Light")
        #expect(settings.sidebarPresentation == .full)
        #expect(!settings.saveTerminalHistory)
        #expect(settings.completedTerminalOutput == nil)
        #expect(community.stringArray(forKey: "recentBWMWiFiHosts") == nil)
        settings.saveTerminalHistory = true
        community.set(["192.0.2.20"], forKey: "recentBWMWiFiHosts")
        #expect(full.stringArray(forKey: "recentBWMWiFiHosts") == ["192.0.2.10"])
        #expect(full.string(forKey: "completedTerminalOutput") == "Full terminal")
    }

    @Test func terminalFilesDoNotCrossApplicationRoots() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let full = root.appending(path: "Full/Logs")
        let community = root.appending(path: "Community/Logs")
        try FileManager.default.createDirectory(at: full, withIntermediateDirectories: true)
        try JSONEncoder().encode(["full-only-command"]).write(to: full.appending(path: "terminal-history.json"))
        let snippet = TerminalSnippet(id: UUID(), name: "Full command", command: "hw version")
        try JSONEncoder().encode([snippet]).write(to: full.appending(path: "terminal-snippets.json"))
        let history = TerminalHistory(fileURL: community.appending(path: "terminal-history.json"))
        history.setPersistence(true)
        #expect(history.commands.isEmpty)
        #expect(TerminalSnippetStore(fileURL: community.appending(path: "terminal-snippets.json")).snippets.isEmpty)
        #expect(try JSONDecoder().decode([String].self, from: Data(contentsOf: full.appending(path: "terminal-history.json"))) == ["full-only-command"])
    }

    @Test func libraryAndSessionsDoNotCrossApplicationRoots() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fullSessions = ResearchSessionStore(rootURL: root.appending(path: "Full/Sessions"))
        let communitySessions = ResearchSessionStore(rootURL: root.appending(path: "Community/Sessions"))
        _ = try fullSessions.create(name: "Full-only session")
        #expect(try communitySessions.load().isEmpty)
        #expect(try fullSessions.load().count == 1)
        let fullLibrary = root.appending(path: "Full/Library")
        let communityLibrary = root.appending(path: "Community/Library")
        try FileManager.default.createDirectory(at: fullLibrary, withIntermediateDirectories: true)
        try Data("private-full-data".utf8).write(to: fullLibrary.appending(path: "marker"))
        #expect(try CardLibraryStore(rootURL: communityLibrary).load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: communityLibrary.path))
        #expect(FileManager.default.fileExists(atPath: fullLibrary.appending(path: "marker").path))
    }

    @Test func wifiPasswordIsOnlyUsedForInMemoryProvisioning() throws {
        let password = "synthetic-password-" + UUID().uuidString
        let config = BWMWiFiConfiguration(ssid: "Synthetic", password: password, port: 7777, hostname: "")
        #expect(try config.command().contains(password))
        #expect(BWMOutputParser.safeProvisioningLine("device password: " + password).isEmpty)
        let suite = "IsolationWiFi." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["192.0.2.30"], forKey: "recentBWMWiFiHosts")
        #expect(!String(describing: defaults.dictionaryRepresentation()).contains(password))
        #expect(defaults.stringArray(forKey: "recentBWMWiFiHosts") == ["192.0.2.30"])
    }
}
