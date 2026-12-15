import Foundation
import Observation
import SwiftUI
import UIKit

nonisolated enum ClientLocation {
    static var bundledURL: URL? { nil }
}

enum ConnectionClientRoute: String, CaseIterable, Hashable {
    case proxmark5, proxmark3, iCopyXFlash
}

enum MobileDestination: String, CaseIterable, Identifiable, Codable {
    case home = "Home", scan = "Scan", library = "Library", compare = "Compare", write = "Write"
    case emulate = "Emulate", device = "Device", terminal = "Terminal", keys = "Key Vault"
    case security = "Security Tools", sessions = "Sessions", settings = "Settings"
    var id: String { rawValue }
    var canHide: Bool { self != .home && self != .settings }
    var requiresUnlockedWorkspace: Bool { self == .write || self == .security || self == .terminal }
    var symbol: String {
        switch self {
        case .home: "house"
        case .scan: "dot.radiowaves.left.and.right"
        case .library: "creditcard"
        case .compare: "square.on.square"
        case .write: "square.and.pencil"
        case .emulate: "radiowaves.left.and.right"
        case .device: "cpu"
        case .terminal: "terminal"
        case .keys: "key"
        case .security: "lock.shield"
        case .sessions: "folder"
        case .settings: "gearshape"
        }
    }
}

struct MobileCapabilities: Equatable {
    let supportsDirectUSB = false
    let supportsBLE = true
    let supportsWiFiTCP = true
    let supportsNativeClient = true
    var supportsFirmwareFlashForCurrentTransport: Bool { false }
    var supportsBWMUpdateForCurrentTransport: Bool { false }
    var supportsTerminalForCurrentTransport: Bool { false }
    var supportsWriteForCurrentReaderTransport: Bool { false }
    static let clientReason = "Connect a positively identified compatible reader."
}

struct MobileWorkspaceSnapshot: Codable, Equatable {
    let split: Bool
    let primary: String
    let secondary: String
    let primaryOnRight: Bool
    let fraction: CGFloat

    func resolve(_ name: String, allowed: (MobileDestination) -> Bool) -> MobileDestination {
        guard let route = MobileDestination(rawValue: name), allowed(route) else { return .home }
        return route
    }
}

@MainActor @Observable final class MobilePreferences {
    var dark: Bool { didSet { defaults.set(dark, forKey: "dark") } }
    var restoreWorkspace: Bool {
        didSet {
            defaults.set(restoreWorkspace, forKey: "restoreWorkspace")
            if !restoreWorkspace { defaults.removeObject(forKey: "workspaceLayout") }
        }
    }
    var startFromLastTab: Bool { didSet { defaults.set(startFromLastTab, forKey: "startFromLastTab") } }
    var persistOutput: Bool { didSet { defaults.set(persistOutput, forKey: "persistOutput") } }
    var persistHistory: Bool { didSet { defaults.set(persistHistory, forKey: "persistHistory"); if oldValue != persistHistory { onHistoryPersistenceChange?(persistHistory) } } }
    @ObservationIgnored var onHistoryPersistenceChange: ((Bool) -> Void)?
    var keyboardMode: Bool? { didSet { defaults.set(keyboardMode, forKey: "keyboardMode") } }
    var autoCopy: Bool { didSet { defaults.set(autoCopy, forKey: "autoCopy") } }
    var lastDestination: String { didSet { defaults.set(lastDestination, forKey: "lastDestination") } }
    var wifiHost: String { didSet { defaults.set(wifiHost, forKey: "wifiHost") } }
    var wifiPort: Int { didSet { defaults.set(wifiPort, forKey: "wifiPort") } }
    private(set) var recentWiFiEndpoints: [MobileWiFiEndpoint]
    var menuMode: MobileMenuMode { didSet { defaults.set(menuMode.rawValue, forKey: "menuMode") } }
    var autoHideMenu: Bool { didSet { defaults.set(autoHideMenu, forKey: "autoHideMenu") } }
    var splitOrientation: MobileSplitOrientation { didSet { defaults.set(splitOrientation.rawValue, forKey: "splitOrientation") } }
    var autoSplitOnDuoOpen: Bool { didSet { defaults.set(autoSplitOnDuoOpen, forKey: "autoSplitOnDuoOpen") } }
    var duoSecondView: MobileDuoSecondView { didSet { defaults.set(duoSecondView.rawValue, forKey: "duoSecondView") } }
    var duoDefaultDestination: MobileDestination { didSet { defaults.set(duoDefaultDestination.rawValue, forKey: "duoDefaultDestination") } }
    private var storedDuoViewOnePercent: Int
    var duoViewOnePercent: Int {
        get { storedDuoViewOnePercent }
        set {
            storedDuoViewOnePercent = MobileDuoSplitRatio.clamped(newValue)
            defaults.set(storedDuoViewOnePercent, forKey: "duoViewOnePercent")
        }
    }
    private(set) var menuOrder: [MobileDestination]
    private(set) var hiddenDestinations: Set<MobileDestination>
    private let defaults: UserDefaults
    func visibleDestinations() -> [MobileDestination] { menuOrder.filter { !hiddenDestinations.contains($0) } + [.settings] }
    func setVisible(_ visible: Bool, for destination: MobileDestination) {
        guard destination.canHide else { return }
        if visible { hiddenDestinations.remove(destination) } else { hiddenDestinations.insert(destination) }
        persistMenu()
    }
    func moveMenu(from offsets: IndexSet, to target: Int) {
        menuOrder.move(fromOffsets: offsets, toOffset: target)
        persistMenu()
    }
    func resetMenu() {
        menuOrder = MobileDestination.allCases.filter { $0 != .settings }
        hiddenDestinations = []
        persistMenu()
    }
    private func persistMenu() {
        defaults.set(menuOrder.map(\.rawValue), forKey: "menuOrder")
        defaults.set(hiddenDestinations.map(\.rawValue), forKey: "hiddenDestinations")
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoHideMenu = defaults.bool(forKey: "autoHideMenu")
        let savedMenuMode = defaults.string(forKey: "menuMode")
        menuMode = savedMenuMode == "autoHide" ? .hidden : savedMenuMode.flatMap(MobileMenuMode.init(rawValue:)) ?? .full
        if savedMenuMode == "autoHide" { defaults.set(MobileMenuMode.hidden.rawValue, forKey: "menuMode") }
        splitOrientation = defaults.string(forKey: "splitOrientation").flatMap(MobileSplitOrientation.init(rawValue:)) ?? .auto
        autoSplitOnDuoOpen = defaults.bool(forKey: "autoSplitOnDuoOpen")
        duoSecondView = defaults.string(forKey: "duoSecondView").flatMap(MobileDuoSecondView.init(rawValue:)) ?? .terminal
        let savedDuoDestination = defaults.string(forKey: "duoDefaultDestination").flatMap(MobileDestination.init(rawValue:))
        duoDefaultDestination = savedDuoDestination == .terminal ? .home : savedDuoDestination ?? .home
        let initialDuoViewOnePercent = MobileDuoSplitRatio.clamped(
            (defaults.object(forKey: "duoViewOnePercent") as? Int) ??
            MobileDuoSplitRatio.legacyPercent(defaults.string(forKey: "duoDefaultSplit")) ??
            MobileDuoSplitRatio.defaultViewOnePercent)
        storedDuoViewOnePercent = initialDuoViewOnePercent
        if defaults.object(forKey: "duoViewOnePercent") as? Int != initialDuoViewOnePercent {
            defaults.set(initialDuoViewOnePercent, forKey: "duoViewOnePercent")
        }
        var ordered: [MobileDestination] = []
        for raw in (defaults.stringArray(forKey: "menuOrder") ?? []) + MobileDestination.allCases.map(\.rawValue) {
            if let route = MobileDestination(rawValue: raw), route != .settings, !ordered.contains(route) { ordered.append(route) }
        }
        menuOrder = ordered
        hiddenDestinations = Set((defaults.stringArray(forKey: "hiddenDestinations") ?? []).compactMap(MobileDestination.init(rawValue:)).filter(\.canHide))
        dark = defaults.object(forKey: "dark") as? Bool ?? true
        restoreWorkspace = defaults.bool(forKey: "restoreWorkspace")
        startFromLastTab = defaults.object(forKey: "startFromLastTab") as? Bool ?? defaults.bool(forKey: "restoreDestination")
        persistOutput = defaults.bool(forKey: "persistOutput")
        persistHistory = defaults.bool(forKey: "persistHistory")
        keyboardMode = defaults.object(forKey: "keyboardMode") as? Bool
        autoCopy = defaults.bool(forKey: "autoCopy")
        lastDestination = defaults.string(forKey: "lastDestination") ?? MobileDestination.home.rawValue
        wifiHost = defaults.string(forKey: "wifiHost") ?? ""
        wifiPort = defaults.object(forKey: "wifiPort") as? Int ?? 7777
        recentWiFiEndpoints = (defaults.data(forKey: "recentWiFiEndpoints").flatMap { try? JSONDecoder().decode([MobileWiFiEndpoint].self, from: $0) }) ?? []
    }
    func rememberWiFiEndpoint(_ endpoint: MobileWiFiEndpoint) {
        recentWiFiEndpoints.removeAll { $0 == endpoint }
        recentWiFiEndpoints.insert(endpoint, at: 0)
        recentWiFiEndpoints = Array(recentWiFiEndpoints.prefix(5))
        if let encoded = try? JSONEncoder().encode(recentWiFiEndpoints) { defaults.set(encoded, forKey: "recentWiFiEndpoints") }
    }
    func savedWorkspace() -> MobileWorkspaceSnapshot? {
        guard restoreWorkspace, let data = defaults.data(forKey: "workspaceLayout"),
              let layout = try? JSONDecoder().decode(MobileWorkspaceSnapshot.self, from: data),
              layout.fraction.isFinite else { return nil }
        return layout
    }

    func saveWorkspace(_ layout: MobileWorkspaceSnapshot) {
        guard restoreWorkspace, let data = try? JSONEncoder().encode(layout) else { return }
        defaults.set(data, forKey: "workspaceLayout")
    }

    func initialDestination(readOnly: Bool) -> MobileDestination {
        guard startFromLastTab, let destination = MobileDestination(rawValue: lastDestination),
              !(destination.requiresUnlockedWorkspace && readOnly), visibleDestinations().contains(destination) else { return .home }
        return destination
    }
}

@MainActor @Observable final class MobileData {
    let root: URL
    let preferences: MobilePreferences
    let snippets: TerminalSnippetStore
    let sessionStore: ResearchSessionStore
    let libraryStore: CardLibraryStore
    let vault: KeyVault
    let dictionaryStore: KeyDictionaryStore
    let captureStore: DeepCaptureStore
    let artifactStore: LibraryArtifactStore
    private(set) var dictionaries: [KeyDictionary] = []
    private(set) var cards: [SavedCard] = []
    private(set) var sessions: [ResearchSession] = []
    var activity = MobileActivityDocument()
    var readOnly = true
    var error: String?
    var isSampleData = false
    let capabilities = MobileCapabilities()
    let catalog: ReviewedTerminalCatalog?
    let commandMetadata: IcemanCommandMetadata?
    var terminalOutput = ""
    var terminalHistory: [String] = []
    init(root: URL? = nil, defaults: UserDefaults = .standard) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "ProxCmdCommunityMobile")
        let root = self.root
        preferences = MobilePreferences(defaults: defaults)
        snippets = TerminalSnippetStore(fileURL: root.appending(path: "Terminal/snippets.json"))
        sessionStore = ResearchSessionStore(rootURL: root.appending(path: "Sessions"))
        libraryStore = CardLibraryStore(rootURL: root.appending(path: "Library"))
        captureStore = DeepCaptureStore(libraryRootURL: root.appending(path: "Library"))
        artifactStore = LibraryArtifactStore(libraryRootURL: root.appending(path: "Library"))
        vault = KeyVault(store: KeyVaultStore(fileURL: root.appending(path: "Keys/Vault/keys.json"), secrets: KeychainKeySecretStore(service: "dev.singhsoftware.proxcmd.community.mobile.keyvault")))
        dictionaryStore = KeyDictionaryStore(rootURL: root.appending(path: "Keys"), baselineURL: Bundle.main.bundleURL.appending(path: "Iceman/dictionaries"))
        if let url = Bundle.main.url(forResource: "TerminalCommandCatalog", withExtension: "json"), let data = try? Data(contentsOf: url) {
            catalog = try? JSONDecoder().decode(ReviewedTerminalCatalog.self, from: data)
            if let catalog {
                let entries = catalog.commands.map { IcemanCommandEntry(command: $0.command, description: $0.humanDescription, usage: $0.usage, isGroup: $0.isGroup, humanHelp: $0.humanHelp, rawHelp: $0.rawHelp, originalDescription: $0.originalDescription) }
                commandMetadata = try? IcemanCommandMetadata(data: JSONEncoder().encode(["commands": Dictionary(uniqueKeysWithValues: entries.map { ($0.command, $0) })]))
            } else { commandMetadata = nil }
        } else { catalog = nil; commandMetadata = nil }
        if preferences.persistOutput { terminalOutput = (try? String(contentsOf: root.appending(path: "Terminal/output.txt"), encoding: .utf8)) ?? "" }
        if preferences.persistHistory, let data = try? Data(contentsOf: root.appending(path: "Terminal/history.json")) { terminalHistory = (try? JSONDecoder().decode([String].self, from: data)) ?? [] }
        if let bytes = try? Data(contentsOf: root.appending(path: "activity.json")), let saved = try? JSONDecoder().decode(MobileActivityDocument.self, from: bytes) { activity = saved }
        reload()
        preferences.onHistoryPersistenceChange = { [weak self] enabled in
            guard enabled, let self else { return }
            let stored = (try? Data(contentsOf: self.root.appending(path: "Terminal/history.json"))).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            self.terminalHistory = Array((self.terminalHistory + stored).prefix(500))
            self.persistTerminal()
        }
    }
    var destinations: [MobileDestination] { preferences.visibleDestinations() }
    func canNavigate(_ destination: MobileDestination) -> Bool { destinations.contains(destination) && !(readOnly && destination.requiresUnlockedWorkspace) }
    func reload() {
        do { cards = try libraryStore.load(); sessions = try sessionStore.load(); dictionaries = try dictionaryStore.load() }
        catch { self.error = error.localizedDescription }
    }
    func save(_ card: SavedCard, profile: DeviceProfile? = nil) throws {
        let isNew = !cards.contains { $0.id == card.id }
        try libraryStore.save(card); reload()
        if isNew, let profile { recordActivity(.save, profile: profile, subject: card.identity.identifier, technology: card.identity.technology, frequency: card.identity.frequency) }
    }
    func favorite(_ card: SavedCard) throws {
        var changed = card; changed.isFavorite.toggle(); try save(changed)
    }
    func createSession(_ name: String) throws { _ = try sessionStore.create(name: name); reload() }
#if DEBUG
    func installSampleData() throws {
        guard ProcessInfo.processInfo.arguments.contains("--mobile-ui-testing"),
              root.path.contains("/MobileQA/") else { return }
        if cards.isEmpty {
            let now = Date()
            let hf = SavedCard(id: UUID(uuidString: "A214B40B-C114-4A77-8737-002100000001")!,
                               name: "iCLASS SE Fob",
                               identity: PhysicalCardIdentity(technology: "iCLASS / PicoPass", frequency: .hf,
                                                              identifier: "03 01 02 03 04 05 06 07"),
                               readInformation: nil, scanRawOutput: "[+] iCLASS / PicoPass\n[+] CSN: 03 01 02 03 04 05 06 07",
                               readRawOutput: "[+] Card type: PicoPass 2K\n[+] Application areas: 2", createdAt: now, lastSeenAt: now)
            let lf = SavedCard(id: UUID(uuidString: "A214B40B-C114-4A77-8737-002100000002")!,
                               name: "EM410x Key Fob",
                               identity: PhysicalCardIdentity(technology: "EM410x", frequency: .lf,
                                                              identifier: "01 02 03 04 05"),
                               readInformation: nil, scanRawOutput: "[+] EM410x\n[+] ID: 01 02 03 04 05",
                               readRawOutput: "[+] EM410x ID: 01 02 03 04 05", createdAt: now, lastSeenAt: now)
            try save(hf)
            try save(lf)
            try favorite(hf)
        }
        if sessions.isEmpty { try createSession("Field Session") }
        activity = MobileActivityDocument(counts: ["scan": 5, "read": 3, "save": 2],
            entries: [
                MobileActivity(id: UUID(), event: "read", reader: "Proxmark5", date: .now),
                MobileActivity(id: UUID(), event: "scan", reader: "Proxmark5", date: .now.addingTimeInterval(-120)),
                MobileActivity(id: UUID(), event: "save", reader: "Proxmark5", date: .now.addingTimeInterval(-360))
            ])
        terminalOutput = """
        ProxCmd_ > hw version

        [ Proxmark5 ]
        [ Client ]
        \(MobileClientIdentity.display)

        [ Model ]
        Firmware: PM5 · v4.23346 (Development Build)
        External flash: present

        [ Hardware ]
        MCU: AT32F437
        Program memory: 1024 KB, Used: 371898 bytes (35%)
        """
        if terminalHistory.isEmpty { terminalHistory = ["hw version"] }
        isSampleData = true
    }
#endif
    func deleteSession(_ id: UUID) throws { try sessionStore.delete(id: id); reload() }
    func recordTerminalCommand(_ command: String) {
        terminalHistory.insert(command, at: 0)
        terminalHistory = Array(terminalHistory.prefix(500))
        if preferences.persistHistory { persistTerminal() }
    }
    func finishTerminal(command: String, result: NativeCommandResult) {
        terminalOutput = result.output
        if result.cancelled { terminalOutput += "\nStopped by user." }
        else if result.status != 0 { terminalOutput += "\nCommand ended with status \(result.status)." }
        if preferences.persistOutput { persistTerminal() }
        if preferences.autoCopy { UIPasteboard.general.string = terminalOutput }
    }
    func clearTerminalHistory() throws {
        let folder = root.appending(path: "Terminal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([String]()).write(to: folder.appending(path: "history.json"), options: .atomic)
        terminalHistory = []
    }
    func clearTerminalOutput() throws {
        if preferences.persistOutput {
            let folder = root.appending(path: "Terminal")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "".write(to: folder.appending(path: "output.txt"), atomically: true, encoding: .utf8)
        }
        terminalOutput = ""
    }
    private func persistTerminal() {
        do {
            let folder = root.appending(path: "Terminal")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if preferences.persistOutput { try String(terminalOutput.suffix(200_000)).write(to: folder.appending(path: "output.txt"), atomically: true, encoding: .utf8) }
            if preferences.persistHistory { try JSONEncoder().encode(terminalHistory).write(to: folder.appending(path: "history.json"), options: .atomic) }
        } catch { self.error = error.localizedDescription }
    }
}

struct MobilePalette {
    let dark: Bool
    var canvas: Color { Color(dark ? "ThemeBackground" : "ThemeBackground") }
    var card: Color { Color("ThemeSurface") }
    var primary: Color { Color("ThemePrimary") }
    var accent: Color { Color("ThemeGreen") }
}
