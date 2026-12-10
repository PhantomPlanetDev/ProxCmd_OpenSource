import Foundation
import Observation

enum SidebarPresentation: String, CaseIterable, Identifiable {
    case full = "Full"
    case slim = "Slim"
    case hidden = "Hidden"

    var id: String { rawValue }
    var next: Self {
        switch self {
        case .full: .slim
        case .slim: .hidden
        case .hidden: .full
        }
    }
}

private struct SidebarPreferencesDocument: Codable {
    var order: [String]
    var hidden: [String]
}

@MainActor
@Observable
final class AppPreferences {
    private static let defaultHidden: Set<AppSection> = [.keys, .securityTools, .sessions]
    private(set) var sidebarOrder: [AppSection]
    private(set) var hiddenSections: Set<AppSection>
    var automaticallyDiscoverDevices: Bool { didSet { defaults.set(automaticallyDiscoverDevices, forKey: "automaticallyDiscoverDevices") } }
    var automaticallyConnectDevices: Bool { didSet { defaults.set(automaticallyConnectDevices, forKey: "automaticallyConnectDevices") } }
    var pauseChargingOnUSB: Bool { didSet { defaults.set(pauseChargingOnUSB, forKey: "pauseChargingOnUSB") } }
    var selectedConnectionRoute: ConnectionClientRoute? {
        didSet {
            if let selectedConnectionRoute {
                defaults.set(selectedConnectionRoute.rawValue, forKey: "selectedConnectionRoute")
            } else {
                defaults.removeObject(forKey: "selectedConnectionRoute")
            }
        }
    }
    var appearance: AppAppearance { didSet { defaults.set(appearance.rawValue, forKey: "appAppearance") } }
    var restoreTerminalOutput: Bool { didSet { defaults.set(restoreTerminalOutput, forKey: "restoreTerminalOutput") } }
    var startFromLastTab: Bool { didSet { defaults.set(startFromLastTab, forKey: "startFromLastTab") } }
    var lastOpenedTab: String? { didSet { defaults.set(lastOpenedTab, forKey: "lastOpenedTab") } }
    var completedTerminalOutput: String? { defaults.string(forKey: "completedTerminalOutput") }

    func retainTerminalOutput(_ output: String) {
        defaults.set(String(output.suffix(200_000)), forKey: "completedTerminalOutput")
    }

    func startupDestination(readOnly: Bool) -> AppSection {
        guard startFromLastTab, let raw = lastOpenedTab, let section = AppSection(rawValue: raw),
              section != .analyze,
              section == .settings || visibleSections.contains(section),
              !readOnly || (section != .write && section != .securityTools && section != .terminal) else { return .home }
        return section
    }

    var saveTerminalHistory: Bool { didSet { defaults.set(saveTerminalHistory, forKey: "saveTerminalHistory") } }
    var autoCopyTerminalOutput: Bool { didSet { defaults.set(autoCopyTerminalOutput, forKey: "autoCopyTerminalOutput") } }
    var showTerminalTimestamps: Bool { didSet { defaults.set(showTerminalTimestamps, forKey: "showTerminalTimestamps") } }
    var developerMode: Bool { didSet { defaults.set(developerMode, forKey: "developerMode") } }
    var sidebarPresentation: SidebarPresentation {
        didSet { defaults.set(sidebarPresentation.rawValue, forKey: "sidebarPresentation") }
    }
    private let defaults: UserDefaults

    var visibleSections: [AppSection] { sidebarOrder.filter { !hiddenSections.contains($0) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: "appAppearance").flatMap(AppAppearance.init(rawValue:)) ?? .dark
        restoreTerminalOutput = defaults.bool(forKey: "restoreTerminalOutput")
        startFromLastTab = defaults.bool(forKey: "startFromLastTab")
        lastOpenedTab = defaults.string(forKey: "lastOpenedTab")
        let document = defaults.data(forKey: "sidebarPreferences").flatMap {
            try? JSONDecoder().decode(SidebarPreferencesDocument.self, from: $0)
        }
        let savedOrder = document?.order.compactMap(AppSection.init(rawValue:)) ?? []
        let savedHidden = Set((document?.hidden ?? []).compactMap(AppSection.init(rawValue:)).filter(\.canHide))
        sidebarOrder = Self.mergedOrder(savedOrder)
        hiddenSections = document == nil ? Self.defaultHidden : savedHidden
        automaticallyDiscoverDevices = defaults.object(forKey: "automaticallyDiscoverDevices") as? Bool ?? true
        automaticallyConnectDevices = defaults.object(forKey: "automaticallyConnectDevices") as? Bool ?? false
        pauseChargingOnUSB = defaults.object(forKey: "pauseChargingOnUSB") as? Bool ?? true
        selectedConnectionRoute = defaults.string(forKey: "selectedConnectionRoute").flatMap(ConnectionClientRoute.init(rawValue:))
        saveTerminalHistory = defaults.object(forKey: "saveTerminalHistory") as? Bool ?? false
        autoCopyTerminalOutput = defaults.object(forKey: "autoCopyTerminalOutput") as? Bool ?? false
        showTerminalTimestamps = defaults.object(forKey: "showTerminalTimestamps") as? Bool ?? false
        developerMode = defaults.object(forKey: "developerMode") as? Bool ?? false
        sidebarPresentation = defaults.string(forKey: "sidebarPresentation").flatMap(SidebarPresentation.init(rawValue:)) ?? .full
        defaults.removeObject(forKey: "autoHideSidebar")
    }

    static func mergedOrder(_ saved: [AppSection]) -> [AppSection] {
        var result: [AppSection] = []
        for section in saved + AppSection.defaultOrder where section != .settings && section != .analyze && !result.contains(section) {
            result.append(section)
        }
        if !saved.contains(.securityTools), let index = result.firstIndex(of: .keys) {
            result.removeAll { $0 == .securityTools }
            result.insert(.securityTools, at: index + 1)
        }
        return result
    }

    func move(from offsets: IndexSet, to destination: Int) {
        let moved = offsets.map { sidebarOrder[$0] }
        let insertion = destination - offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { sidebarOrder.remove(at: index) }
        sidebarOrder.insert(contentsOf: moved, at: max(0, min(insertion, sidebarOrder.count)))
        persistSidebar()
    }

    func moveDisplayed(from offsets: IndexSet, to destination: Int) { move(from: offsets, to: destination) }

    func setVisible(_ visible: Bool, for section: AppSection) {
        guard section.canHide, section != .analyze else { return }
        if visible { hiddenSections.remove(section) } else { hiddenSections.insert(section) }
        persistSidebar()
    }

    func resetSidebar() {
        sidebarOrder = AppSection.defaultOrder
        hiddenSections = Self.defaultHidden
        persistSidebar()
    }

    func resetGeneral() {
        automaticallyDiscoverDevices = true
        automaticallyConnectDevices = false
        pauseChargingOnUSB = true
        selectedConnectionRoute = nil
        restoreTerminalOutput = false
        startFromLastTab = false
        saveTerminalHistory = false
        showTerminalTimestamps = false
        autoCopyTerminalOutput = false
        developerMode = false
    }

    private func persistSidebar() {
        let document = SidebarPreferencesDocument(order: sidebarOrder.map(\.rawValue), hidden: hiddenSections.map(\.rawValue))
        if let data = try? JSONEncoder().encode(document) {
            defaults.set(data, forKey: "sidebarPreferences")
        }
    }
}
