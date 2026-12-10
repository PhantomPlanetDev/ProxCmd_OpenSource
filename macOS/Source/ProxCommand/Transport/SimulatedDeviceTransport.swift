import Foundation

enum SimulationScenario: String, CaseIterable, Identifiable {
    case iclass = "iCLASS"
    case iso14443A = "ISO 14443-A"
    case em410x = "EM410x"
    case noTag = "No tag"
    case malformed = "Unparsed output"

    var id: String { rawValue }
}

@MainActor
final class SimulatedDeviceTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var scenario = SimulationScenario.iclass
    private(set) var connected = false
    private(set) var sentCommands: [DeviceCommand] = []
    private(set) var connectedExecutable: URL?
    private let fixtures: [String: String]

    init(fixtures: [String: String]? = nil) {
        self.fixtures = fixtures ?? Self.bundledFixtures()
    }

    func availableEndpoints() -> [ConnectionEndpoint] {
        [ConnectionEndpoint(transport: .simulated, address: "simulation://pm5")]
    }

    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {
        guard endpoint.transport == .simulated else { throw CocoaError(.featureUnsupported) }
        connectedExecutable = executable
        connected = true
    }

    func send(_ command: DeviceCommand) throws {
        guard connected else { throw CocoaError(.fileReadNoPermission) }
        sentCommands.append(command)
        guard let output = output(for: command) else { throw CocoaError(.featureUnsupported) }
        Task { @MainActor [weak self] in
            guard let self, connected else { return }
            onOutput?(Data(output.utf8))
            onCommandCompleted?()
        }
    }

    func disconnect() { connected = false }

    func simulateDisconnect() {
        guard connected else { return }
        connected = false
        onFailure?("Simulated device disconnected.")
    }

    private func output(for command: DeviceCommand) -> String? {
        if command == .version { return fixtures["pm5-version"] }
        switch scenario {
        case .iclass:
            if command == .hfSearch { return fixtures["iclass-scan"] }
            if command == .iclassInfo { return fixtures["iclass-info"] }
            if command == .lfSearch { return fixtures["lf-no-tag"] }
        case .iso14443A:
            if command == .hfSearch { return fixtures["iso14a-scan"] }
            if command == .iso14443AInfo { return fixtures["iso14a-info"] }
            if command == .lfSearch { return fixtures["lf-no-tag"] }
        case .em410x:
            if command == .lfSearch { return fixtures["em410x-scan"] }
            if command == .em410xReader { return fixtures["em410x-reader"] }
            if command == .hfSearch { return fixtures["hf-no-tag"] }
        case .noTag:
            if command == .hfSearch { return fixtures["hf-no-tag"] }
            if command == .lfSearch { return fixtures["lf-no-tag"] }
        case .malformed:
            if command == .hfSearch { return "[usb|script] pm5 --> hf search\n[?] Unrecognized response\n" }
            if command == .lfSearch { return "[usb|script] pm5 --> lf search\n[?] Unrecognized response\n" }
        }
        return nil
    }

    private static func bundledFixtures() -> [String: String] {
        let names = ["pm5-version", "iclass-scan", "iclass-info", "iso14a-scan", "iso14a-info",
                     "em410x-scan", "em410x-reader", "hf-no-tag", "lf-no-tag"]
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return (name, text)
        })
    }
}
