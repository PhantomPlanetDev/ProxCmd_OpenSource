import Foundation

@MainActor
final class ClientProcess: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var onEmulationStarted: (() -> Void)?
    private var monitor: Task<Void, Never>?
    private var completionMarker: String?
    private var emulationIdentifier: String?
    private var iclassEmulation: IClassEmulationSession?
    private var parser = DeviceOutputParser()
    private var process: Process?
    private var input: Pipe?
    private var retiringProcesses: [Process] = []
    private var sessionID = UUID()

    func availableEndpoints() -> [ConnectionEndpoint] {
        SerialPorts.available().map { ConnectionEndpoint(transport: .usb, address: $0) }
    }

    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {
        guard endpoint.isValidClientEndpoint else { throw CocoaError(.featureUnsupported) }
        guard AutomaticConnectionPolicy.allowsClientConnection(endpoint: endpoint,
                automatedTestHost: AutomaticConnectionPolicy.isAutomatedTestHost,
                physicalUSBAddresses: AutomaticConnectionPolicy.isAutomatedTestHost ? SerialPorts.available() : []) else {
            throw BWMError.unavailable("Physical USB connections are disabled in the automated test host.")
        }
        retiringProcesses.removeAll { !$0.isRunning }
        guard retiringProcesses.isEmpty else { throw BWMError.unavailable("The previous client is closing. Try connecting again.") }
        disconnect()
        parser = DeviceOutputParser()
        let sessionID = UUID()
        self.sessionID = sessionID
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["--incognito", "-p", endpoint.processAddress, "-f"]
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        self.process = process
        self.input = input
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                if endpoint.transport == .usb && !availableEndpoints().contains(endpoint) {
                    onFailure?("USB device disconnected.")
                    return
                }
            }
        }
        try? output.fileHandleForWriting.close()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sessionID == sessionID else { return }
                    self.receive(data)
                }
            }
            process.waitUntilExit()
            try? output.fileHandleForReading.close()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sessionID == sessionID else { return }
                self.onOutput?(Data(self.parser.finish().utf8))
                self.monitor?.cancel()
                self.completionMarker = nil
                self.emulationIdentifier = nil
                self.iclassEmulation = nil
                self.process = nil
                self.input = nil
                self.onExit?(process.terminationStatus)
            }
        }
    }

    func send(_ command: DeviceCommand) throws {
        try sendTerminal(command.pm5Command, inlineCompletion: true)
    }

    func sendBWM(_ command: BWMCommand) throws {
        try sendTerminal(command.input(), inlineCompletion: true)
    }

    func sendSecurity(_ command: SecurityCommand) throws {
        try sendTerminal(command.clientCommand, inlineCompletion: true)
    }

    func sendRecovery(_ command: RecoveryCommand) throws {
        try sendTerminal(command.clientCommand)
    }

    func sendProtectedRead(_ command: ProtectedReadCommand) throws {
        try sendTerminal(command.clientCommand)
    }

    func sendT5577(_ command: T5577Command) throws {
        try sendTerminal(command.clientCommand)
    }

    func sendCredentialWrite(_ command: CredentialWriteCommand) throws {
        try sendTerminal(command.clientCommand)
    }

    func sendTerminal(_ command: String) throws {
        try sendTerminal(command, inlineCompletion: true)
    }

    private func sendTerminal(_ command: String, inlineCompletion: Bool) throws {
        guard completionMarker == nil, emulationIdentifier == nil, iclassEmulation == nil,
              let process, process.isRunning, let input else {
            throw CocoaError(.fileWriteUnknown)
        }
        let marker = "ProxCommand_" + UUID().uuidString
        completionMarker = marker
        do {
            let commandInput = Self.commandInput(command, marker: marker,
                                                  inlineCompletion: inlineCompletion)
            try input.fileHandleForWriting.write(contentsOf: Data(commandInput.utf8))
        } catch {
            completionMarker = nil
            throw error
        }
    }

    nonisolated static func commandInput(_ command: String, marker: String, inlineCompletion: Bool) -> String {
        inlineCompletion ? command + ";rem " + marker + "\n" : command + "\nrem " + marker + "\n"
    }

    func interruptOperation() -> Bool {
        guard completionMarker != nil, let process, process.isRunning, let input else { return false }
        do {
            try input.fileHandleForWriting.write(contentsOf: Data("\n".utf8))
            return true
        } catch { return false }
    }

    func interruptTerminal() -> Bool {
        guard let process, process.isRunning else { return false }
        return kill(process.processIdentifier, SIGINT) == 0
    }

    func startEmulation(_ command: EmulationCommand) throws {
        guard completionMarker == nil, emulationIdentifier == nil, iclassEmulation == nil,
              let process, process.isRunning, let input else { throw CocoaError(.fileWriteUnknown) }
        if let image = command.image {
            let session = try IClassEmulationSession(image: image)
            try input.fileHandleForWriting.write(contentsOf: Data(session.initialInput.utf8))
            iclassEmulation = session
            return
        }
        emulationIdentifier = command.identifier
        do {
            try input.fileHandleForWriting.write(contentsOf: Data((command.clientCommand + "\n").utf8))
        } catch {
            emulationIdentifier = nil
            throw error
        }
    }

    func stopEmulation() throws {
        if let iclassEmulation, let process, process.isRunning, let input {
            if let command = try iclassEmulation.stopInput() {
                try input.fileHandleForWriting.write(contentsOf: Data(command.utf8))
            }
            return
        }
        guard emulationIdentifier != nil, let process, process.isRunning, let input else {
            throw CocoaError(.fileWriteUnknown)
        }
        try input.fileHandleForWriting.write(contentsOf: Data("\n".utf8))
    }

    private func receive(_ data: Data) {
        for line in parser.append(data) {
            if let session = iclassEmulation {
                let isMarker = line.contains(session.marker)
                if !isMarker { onOutput?(Data((line + "\n").utf8)) }
                switch session.consume(line) {
                case .send(let command):
                    do { try input?.fileHandleForWriting.write(contentsOf: Data(command.utf8)) }
                    catch { onFailure?("Could not start iCLASS emulation.") }
                case .started: onEmulationStarted?()
                case .completed:
                    iclassEmulation = nil
                    onCommandCompleted?()
                case .failed(let message):
                    iclassEmulation = nil
                    onFailure?(message)
                case nil: break
                }
                continue
            }
            if let identifier = emulationIdentifier,
               line.hasPrefix("[+] Starting simulating EM Tag ID " + identifier + " clock: ") {
                onEmulationStarted?()
            }
            if emulationIdentifier != nil, line == "[=] Done!" {
                emulationIdentifier = nil
                let marker = "ProxCommand_" + UUID().uuidString
                completionMarker = marker
                do {
                    try input?.fileHandleForWriting.write(contentsOf: Data(("rem " + marker + "\n").utf8))
                } catch { onFailure?("Could not finish emulation session.") }
            }
            if let marker = completionMarker, line.contains(marker) {
                if line.contains("remark: " + marker) {
                    completionMarker = nil
                    onCommandCompleted?()
                }
            } else {
                onOutput?(Data((line + "\n").utf8))
            }
        }
    }

    func waitUntilDisconnected() async throws {
        let deadline = Date().addingTimeInterval(3)
        while retiringProcesses.contains(where: \.isRunning) {
            try Task.checkCancellation()
            guard Date() < deadline else { throw BWMError.unavailable("The previous client session has not closed.") }
            try await Task.sleep(for: .milliseconds(30))
        }
        retiringProcesses.removeAll()
    }

    func disconnect() {
        iclassEmulation = nil
        monitor?.cancel()
        completionMarker = nil
        emulationIdentifier = nil
        sessionID = UUID()
        try? input?.fileHandleForWriting.close()
        input = nil
        if let process, process.isRunning {
            retiringProcesses.append(process)
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        process = nil
    }
}
