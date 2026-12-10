import Foundation
import Observation
import CoreBluetooth
import Network

struct MobilePeripheral: Identifiable, Equatable {
    let id: UUID
    let name: String
    let signal: Int
}

struct MobileWiFiEndpoint: Codable, Hashable, Sendable {
    let host: String
    let port: UInt16
    init(host: String, port: Int) throws {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConnectionEndpoint.validNetworkHost(clean), (1...65535).contains(port) else {
            throw BWMError.unavailable("Enter a valid hostname or IP address and a port from 1 to 65535.")
        }
        self.host = clean
        self.port = UInt16(port)
    }
}

@MainActor @Observable final class MobileReader: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private(set) var state = ConnectionStatus.disconnected
    private(set) var transport: ConnectionTransport?
    private(set) var name = "No reader connected"
    private(set) var peripherals: [MobilePeripheral] = []
    private(set) var searching = false
    private(set) var error: String?
    private(set) var scan: ScanResult?
    private(set) var basicRead: BasicCardInfo?
    private(set) var read: IClassCardInfo?
    private(set) var scanEvidence = MobileScanEvidence()
    var scanRawOutput: String {
        if ["Scan", "Read", "Read Blocks", "Dump"].contains(operation ?? "") { return commandOutput }
        return scanEvidence.hasOperation ? scanEvidence.output : (scan?.rawOutput ?? "")
    }
    var supportsScanMemoryRead: Bool {
        guard supportsCommands, !mock, profile?.hardware.isProxmark5 == true,
              MobileScanAction.supportsMemoryRead(scan) else { return false }
        return (try? MobileScanAction.dump.commands(for: scan)) != nil &&
            (try? MobileScanAction.blocks(first: 0, last: 0).commands(for: scan)) != nil
    }
    private(set) var emulation = EmulationState.idle
    private(set) var quickCard: SavedCard?
    private(set) var operation: String?
    private(set) var mock = false
    var isConnected: Bool { state == .connected }
    var supportsCommands: Bool { isConnected && (mock || profile != nil) }
    private(set) var profile: DeviceProfile?
    private(set) var endpoint = ""
    private(set) var commandOutput = ""
    private(set) var stopping = false
    private let engine = NativeClientEngine.shared
    private var retiring: Task<Void, Never>?
    private var bleWrites: [(Data, @Sendable (Bool) -> Void)] = []
    private var bleOffset = 0
    private var awaitingBLEWrite = false
    private var central: CBCentralManager?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var network: NWConnection?
    private var timeout: Task<Void, Never>?
    private var operationTask: Task<Void, Never>?
    private var handshake = BWMBLEHandshake()
    private var generation = UUID()
    private var outputToken = UUID()
    private var workflow: String?
    private(set) var battery = BWMStatus()
    private(set) var wifiStatus = BWMWiFiStatus()
    private(set) var lastWiFiEndpoint: MobileWiFiEndpoint?
    private var receivedBytes = 0
    private let hardwareAllowed: Bool
    var onActivity: ((MobileActivityEvent, DeviceProfile, String, String?, ScanFrequency?) -> Void)?

    init(hardwareAllowed: Bool = !ProcessInfo.processInfo.arguments.contains("--mobile-ui-testing") && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil) {
        self.hardwareAllowed = hardwareAllowed
        super.init()
    }

    func search() {
        guard hardwareAllowed else { error = "Hardware access is disabled in this test session."; return }
        guard state == .disconnected else { error = "Disconnect before searching for another reader."; return }
        mock = false
        error = nil
        peripherals = []
        discovered = [:]
        searching = true
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else { beginDiscovery() }
    }
    func stopSearch() {
        central?.stopScan()
        searching = false
        timeout?.cancel()
    }
    private func beginDiscovery() {
        guard searching, let central else { return }
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: [CBUUID(string: BWMGATT.service)], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            timeout?.cancel()
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.stopSearch()
            }
        case .unknown, .resetting: break
        default: fail("Bluetooth is unavailable. Enable Bluetooth and allow access in Settings, then search again.")
        }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if searching { beginDiscovery() }
        else if central.state != .poweredOn && transport == .ble { fail("The Bluetooth connection ended. Enable Bluetooth and reconnect.") }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard services.contains(CBUUID(string: BWMGATT.service)) else { return }
        discovered[peripheral.identifier] = peripheral
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "PM5 BWM peripheral"
        let record = MobilePeripheral(id: peripheral.identifier, name: name, signal: RSSI.intValue)
        if let index = peripherals.firstIndex(where: { $0.id == record.id }) { peripherals[index] = record }
        else { peripherals.append(record) }
    }
    func connectBLE(_ id: UUID) {
        guard hardwareAllowed else { error = "Hardware access is disabled in this test session."; return }
        guard state == .disconnected, let central, let peripheral = discovered[id] else { return }
        stopSearch()
        error = nil
        name = peripherals.first(where: { $0.id == id })?.name ?? "PM5 BWM peripheral"
        transport = .ble
        endpoint = id.uuidString
        generation = UUID()
        state = .connecting
        self.peripheral = peripheral
        peripheral.delegate = self
        handshake.connect()
        central.connect(peripheral)
        connectionTimeout()
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        do { try handshake.connected(); peripheral.discoverServices([CBUUID(string: BWMGATT.service)]) }
        catch { fail(error.localizedDescription) }
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { guard peripheral === self.peripheral else { return }; fail(error?.localizedDescription ?? "Bluetooth could not connect. Keep the PM5 nearby and try again.") }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        fail(error?.localizedDescription ?? "The wireless connection ended. Reconnect when the reader is available.")
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: BWMGATT.service) }) else { fail("The PM5 BWM data service was not found."); return }
        peripheral.discoverCharacteristics([CBUUID(string: BWMGATT.characteristic)], for: service)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let value = service.characteristics?.first(where: { $0.uuid == CBUUID(string: BWMGATT.characteristic) }) else { fail("The PM5 BWM data characteristic was not found."); return }
        do {
            try handshake.discovered(service: service.uuid.uuidString, characteristic: value.uuid.uuidString, notify: value.properties.contains(.notify), write: value.properties.contains(.write), withoutResponse: value.properties.contains(.writeWithoutResponse))
            characteristic = value
            peripheral.setNotifyValue(true, for: value)
        } catch { fail(error.localizedDescription) }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic === self.characteristic else { return }
        do {
            guard error == nil else { throw error! }
            try handshake.notified(characteristic.isNotifying)
            beginClient()
        } catch { fail(error.localizedDescription) }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic === self.characteristic else { return }
        if let error { fail(error.localizedDescription) }
        else if let value = characteristic.value { engine.receive(value); receivedBytes += value.count }
    }
    func connectWiFi(_ endpoint: MobileWiFiEndpoint) {
        guard hardwareAllowed else { error = "Hardware access is disabled in this test session."; return }
        guard state == .disconnected else { error = "Disconnect before connecting to another endpoint."; return }
        stopSearch()
        mock = false
        error = nil
        state = .connecting
        transport = .wifi
        name = endpoint.host + ":" + String(endpoint.port)
        self.endpoint = name
        lastWiFiEndpoint = endpoint
        let token = UUID()
        generation = token
        let connection = NWConnection(host: NWEndpoint.Host(endpoint.host), port: NWEndpoint.Port(rawValue: endpoint.port)!, using: .tcp)
        network = connection
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                switch state {
                case .ready: self.receive(connection, token: token); self.beginClient()
                case .failed(let error): self.fail("Wi-Fi connection failed: " + error.localizedDescription + ". Check the endpoint and local network permission.")
                case .waiting(let error): self.error = "Waiting for the local network: " + error.localizedDescription
                default: break
                }
            }
        }
        connection.start(queue: .main)
        connectionTimeout()
    }
    private func receive(_ connection: NWConnection, token: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if let error { self.fail("The Wi-Fi link ended: " + error.localizedDescription); return }
                if let data { self.engine.receive(data) }
                if complete { self.fail("The reader closed the Wi-Fi link. Reconnect when it is available."); return }
                self.receivedBytes = min(4 * 1024 * 1024, self.receivedBytes + (data?.count ?? 0))
                self.receive(connection, token: token)
            }
        }
    }
    private func connectionTimeout() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, self?.state == .connecting else { return }
            self?.fail("The wireless connection timed out. Check that BWM is enabled and the endpoint is reachable.")
        }
    }
    func disconnect() {
        if !mock {
            engine.cancel()
            engine.transportReady(false)
            retiring = Task { await engine.disconnect() }
        }
        for (_, callback) in bleWrites { callback(false) }; bleWrites = []; bleOffset = 0; awaitingBLEWrite = false
        profile = nil
        workflow = nil
        battery = BWMStatus()
        wifiStatus = BWMWiFiStatus()
        endpoint = ""
        stopOperation()
        operation = nil
        stopping = false
        emulation = .idle
        stopSearch()
        generation = UUID()
        network?.stateUpdateHandler = nil
        network?.cancel()
        network = nil
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        self.peripheral = nil
        characteristic = nil
        handshake.disconnect()
        state = .disconnected
        transport = nil
        name = "No reader connected"
        mock = false
    }
    private func fail(_ message: String) { disconnect(); error = message }
    func injectMock(transport: ConnectionTransport = .ble) {
        guard central == nil, network == nil else { return }
        mock = true
        self.transport = transport
        name = "Mock reader · no hardware"
        state = .connected
    }
    func startMockScan(_ frequency: ScanFrequency) {
        guard mock, supportsCommands, operation == nil else { return }
        scan = nil
        read = nil
        basicRead = nil
        scanEvidence = MobileScanEvidence()
        operation = frequency.rawValue + " Scan"
        operationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            let output = frequency == .hf ? "[+] iCLASS / Picopass CSN: 01 02 03 04 05 06 07 08\n[+] Valid iCLASS tag / PicoPass tag found" : "[+] EM 410x ID 0102030405\n[+] Valid EM410x ID found!"
            self.scan = ScanResultParser.parse(output, command: frequency == .hf ? .hfSearch : .lfSearch)
            self.scanEvidence.record(NativeCommandResult(status: 0, output: output), isRead: false)
            self.operation = nil
        }
    }
    func startMockRead() {
        guard mock, supportsCommands, scan?.detection == .detected, operation == nil else { return }
        scanEvidence.begin()
        operation = "Read Card"
        operationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            if self.scan?.frequency == .hf { self.read = IClassCardInfo(technology: "iCLASS / PicoPass", csn: self.scan?.primaryIdentifier, rawOutput: "Mock read · no hardware") }
            if self.scan?.frequency == .lf { self.basicRead = BasicCardInfo(technology: "EM410x", identifier: self.scan?.primaryIdentifier ?? "", identifierLabel: "ID", frequency: .lf, atqa: nil, sak: nil, clock: "RF/64", rawOutput: "Mock EM410x read · no hardware") }
            self.scanEvidence.record(NativeCommandResult(status: 0, output: self.read?.rawOutput ?? self.basicRead?.rawOutput ?? ""), isRead: true)
            self.operation = nil
        }
    }
    func quickReadMock() {
        guard mock, supportsCommands, operation == nil else { return }
        operation = "Quick Read"
        operationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            let basic = BasicCardInfo(technology: "EM410x", identifier: "0102030405", identifierLabel: "ID", frequency: .lf, atqa: nil, sak: nil, clock: "RF/64", rawOutput: "Mock Quick Read · no hardware")
            self.quickCard = SavedCard(id: UUID(), name: "Quick Read · Mock EM410x", identity: PhysicalCardIdentity(technology: "EM410x", frequency: .lf, identifier: basic.identifier), readInformation: nil, basicReadInformation: basic, scanRawOutput: "", readRawOutput: basic.rawOutput, createdAt: .now, lastSeenAt: .now)
            self.operation = nil
        }
    }
    func startMockEmulation(_ card: SavedCard) {
        guard mock, supportsCommands, operation == nil, EmulationCompatibility.command(for: card) != nil else { return }
        operation = "Emulation"
        emulation = .active
    }
    func stopOperation() {
        if mock { operationTask?.cancel(); operationTask = nil; operation = nil; emulation = .idle }
        else if operation != nil { stopping = true; engine.cancel() }
        else if emulation == .active {
            Task { do { _ = try await run("hw break", readOnly: false, label: "Stop Emulation"); emulation = .idle } catch { self.error = error.localizedDescription } }
        }
    }
    private func beginClient() {
        let token = generation
        let previous = retiring
        Task { [self] in
            await previous?.value
            guard generation == token, state == .connecting else { return }
            engine.configure(send: { [weak self] bytes, completion in
                Task { @MainActor in self?.send(bytes, completion: completion) ?? completion(false) }
            }, output: { [weak self] text in Task { @MainActor in guard let self, self.generation == token else { return }; self.commandOutput += text } })
            engine.transportReady(true)
            let result = await engine.connect()
            guard generation == token else { return }
            guard result == 0 else { fail("Client handshake failed (\(result)). The firmware must match Client r\(MobileClientIdentity.capabilities)."); return }
            let identity = await engine.execute("hw version")
            guard generation == token else { return }
            let parsed = DeviceProfileParser.parse(identity.output, endpoint: ConnectionEndpoint(transport: transport ?? .ble, address: endpoint), expectedFamily: .proxmark5)
            guard identity.status == 0, let parsed, parsed.hardware.isProxmark5, parsed.hardware.uniqueIdentifier != nil,
                  IcemanReleaseVersion.normalize(parsed.firmware.version) == IcemanReleaseVersion.normalize("v4.23346") else {
                fail("PM5 identity or Client/Firmware compatibility could not be verified."); return
            }
            profile = parsed; name = parsed.hardware.displayName; state = .connected; timeout?.cancel()
            onActivity?(.connected, parsed, parsed.hardware.uniqueIdentifier ?? "", nil, nil)
        }
    }
    private func send(_ bytes: Data, completion: @escaping @Sendable (Bool) -> Void) {
        if let network {
            network.send(content: bytes, completion: .contentProcessed { error in completion(error == nil) })
        } else if peripheral != nil, characteristic != nil {
            bleWrites.append((bytes, completion)); drainBLE()
        } else { completion(false) }
    }
    private func drainBLE() {
        guard !awaitingBLEWrite, let peripheral, let characteristic else { return }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        while let job = bleWrites.first {
            if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse { return }
            let count = min(peripheral.maximumWriteValueLength(for: type), job.0.count - bleOffset)
            if count == 0 { bleWrites.removeFirst().1(true); bleOffset = 0; continue }
            guard count > 0 else { fail("The BLE characteristic cannot accept client data."); return }
            let chunk = job.0.subdata(in: bleOffset..<(bleOffset + count)); bleOffset += count
            awaitingBLEWrite = type == .withResponse
            peripheral.writeValue(chunk, for: characteristic, type: type)
            if awaitingBLEWrite { return }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic === self.characteristic else { return }
        awaitingBLEWrite = false
        if let error { fail("BLE write failed: " + error.localizedDescription) } else { drainBLE() }
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) { if peripheral === self.peripheral { drainBLE() } }
    func run(_ command: String, readOnly: Bool, label: String = "Command", redacting secret: String? = nil) async throws -> NativeCommandResult {
        let validatedCommand: String
        if label == "Terminal" {
            guard !readOnly else { throw BWMError.unavailable("Unlock Terminal before running a command.") }
            validatedCommand = try MobileTerminalInput.prepare(command)
        } else { validatedCommand = try MobileCommandGate.validate(command, readOnly: readOnly) }
#if DEBUG
        if mock && label == "Terminal" &&
            ProcessInfo.processInfo.arguments.contains("--mobile-terminal-stream-fixture") {
            guard operation == nil else { throw BWMError.unavailable("Another reader operation is active.") }
            operation = label
            commandOutput = ""
            defer { operation = nil }
            for line in 1...24 {
                if operation != label || Task.isCancelled {
                    return NativeCommandResult(status: -5, output: commandOutput, cancelled: true)
                }
                commandOutput += "Sample output line \(line) for \(validatedCommand)\n"
                try await Task.sleep(for: .milliseconds(80))
            }
            return NativeCommandResult(status: 0, output: commandOutput, cancelled: false)
        }
#endif
        guard operation == nil, !mock, state != .connecting, (workflow == nil || workflow == label), (emulation != .active || command == "hw break") else { throw BWMError.unavailable("Another reader operation is active.") }
        operation = label; commandOutput = ""; stopping = false
        let token = generation
        let stream = UUID()
        outputToken = stream
        defer { if generation == token { operation = nil; stopping = false; emulation = .idle }; if outputToken == stream { outputToken = UUID() } }
        await retiring?.value
        guard generation == token else { throw BWMError.unavailable("The reader session ended.") }
        retiring = nil
        if stopping { return NativeCommandResult(status: -5, output: "", cancelled: true) }
        engine.configure(send: { [weak self] bytes, completion in Task { @MainActor in self?.send(bytes, completion: completion) ?? completion(false) } }, output: { [weak self] text in Task { @MainActor in
            guard let self, self.generation == token, self.outputToken == stream else { return }
            if label == "Wi-Fi Setup" { return }
            self.commandOutput += secret.flatMap { $0.isEmpty ? nil : $0 }.map { text.replacingOccurrences(of: $0, with: "[hidden]") } ?? text
        } })
        let result = await engine.execute(validatedCommand)
        let output = secret.flatMap { $0.isEmpty ? nil : $0 }.map { result.output.replacingOccurrences(of: $0, with: "[hidden]") } ?? result.output
        if generation == token { commandOutput = output }
        return NativeCommandResult(status: result.status, output: output, cancelled: result.cancelled)
    }

    func startScan(_ frequency: ScanFrequency) {
        if mock { startMockScan(frequency); return }
        guard supportsCommands, operation == nil else { return }
        scan = nil; read = nil; basicRead = nil
        scanEvidence = MobileScanEvidence()
        let command: DeviceCommand = frequency == .hf ? .hfSearch : .lfSearch
        Task {
            do { let result = try await run(command.pm5Command, readOnly: true, label: "Scan")
                scanEvidence.record(result, isRead: false)
                if result.status == 0 && !result.cancelled && !Task.isCancelled { scan = ScanResultParser.parse(result.output, command: command) }
                if let profile, let scan, scan.detection == .detected, let id = scan.primaryIdentifier {
                    onActivity?(.scan, profile, id, scan.technology, scan.frequency)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    var readUnavailableReason: String? {
        guard let scan, scan.detection == .detected else { return "Scan a supported card first." }
        let command: DeviceCommand
        if scan.technology == "iCLASS / PicoPass" { command = .iclassInfo }
        else if scan.technology == "EM410x" { command = .em410xReader }
        else if scan.technology?.contains("ISO 14443-A") == true { command = .iso14443AInfo }
        else { return "This credential has no supported Read workflow." }
        if mock { return nil }
        do { _ = try MobileCommandGate.validate(command.pm5Command, readOnly: true); return nil }
        catch { return "This Read workflow has not been verified for the current Client." }
    }
    func startRead() {
        if mock { startMockRead(); return }
        guard supportsCommands, operation == nil, let scan, scan.detection == .detected else { return }
        let command: DeviceCommand
        if scan.technology == "iCLASS / PicoPass" { command = .iclassInfo }
        else if scan.technology == "EM410x" { command = .em410xReader }
        else if scan.technology?.contains("ISO 14443-A") == true { command = .iso14443AInfo }
        else { error = "This credential has no supported Read workflow."; return }
        scanEvidence.begin()
        Task {
            do { let result = try await run(command.pm5Command, readOnly: true, label: "Read")
                scanEvidence.record(result, isRead: true)
                guard result.status == 0 && !result.cancelled else { error = "Read did not complete. See Raw Output."; return }
                if command == .iclassInfo { read = IClassInfoParser.parse(result.output) }
                else { basicRead = BasicCardInfoParser.parse(result.output, command: command) }
                if let profile, let id = scan.primaryIdentifier, read != nil || basicRead != nil {
                    onActivity?(.read, profile, id, scan.technology, scan.frequency)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    func startScanMemoryRead(_ action: MobileScanAction) {
        guard supportsScanMemoryRead, operation == nil, let expectedCSN = scan?.primaryIdentifier else { return }
        let commands: [String]
        do { commands = try action.commands(for: scan) }
        catch { self.error = error.localizedDescription; return }
        scanEvidence.begin()
        Task {
            do {
                var completed = 0
                var cancelled = false
                for command in commands {
                    guard supportsCommands, scan?.primaryIdentifier == expectedCSN else { break }
                    let result = try await run(command, readOnly: true, label: commands.count == 1 && command.hasPrefix("hf iclass dump") ? "Dump" : "Read Blocks")
                    scanEvidence.record(result, isRead: true)
                    if case .dump = action { scanEvidence.finishDump(result, expectedCSN: expectedCSN) }
                    if result.status == 0 && !result.cancelled { completed += 1 }
                    if result.cancelled || Task.isCancelled { cancelled = true; break }
                }
                if case .blocks = action { scanEvidence.finishBlocks(completed: completed, requested: commands.count, cancelled: cancelled) }
            } catch { self.error = error.localizedDescription }
        }
    }
    func quickRead() {
        if mock { quickReadMock(); return }
        guard supportsCommands, operation == nil else { return }
        Task {
            do {
                let result = try await run(DeviceCommand.lfSearch.pm5Command, readOnly: true, label: "Quick Read")
                guard result.status == 0, !result.cancelled else { return }
                let found = ScanResultParser.parse(result.output, command: .lfSearch)
                guard let found, found.technology == "EM410x", let id = found.primaryIdentifier else { error = "Quick Read requires a compatible credential payload."; return }
                let response = try await run(DeviceCommand.em410xReader.pm5Command, readOnly: true, label: "Quick Read")
                guard response.status == 0, !response.cancelled else { return }
                let basic = BasicCardInfoParser.parse(response.output, command: .em410xReader)
                quickCard = SavedCard(id: UUID(), name: "Quick Read", identity: PhysicalCardIdentity(technology: "EM410x", frequency: .lf, identifier: id), readInformation: nil, basicReadInformation: basic, scanRawOutput: result.output, readRawOutput: response.output, createdAt: .now, lastSeenAt: .now)
            } catch { self.error = error.localizedDescription }
        }
    }
    func checkKeys(_ command: SecurityCommand, expectedCSN: String, isReadOnly: () -> Bool) async throws -> SecurityCheckResult {
        guard !isReadOnly(), supportsCommands, !mock, operation == nil, workflow == nil,
              profile?.capabilities.contains(.iclassKeyCheck) == true,
              SecurityToolsContext(scan: scan, information: read, readMessage: nil) == .ready else { throw BWMError.unavailable("Read the current iCLASS card with a verified reader and turn Read-Only off before checking keys.") }
        workflow = "Key Check"
        defer { workflow = nil; commandOutput = "" }
        let current = try await run(DeviceCommand.iclassInfo.pm5Command, readOnly: true, label: "Key Check")
        guard !isReadOnly(), !current.cancelled, current.status == 0,
              IClassInfoParser.parse(current.output).csn == expectedCSN else { throw BWMError.unavailable("The current card could not be reverified. No key check started.") }
        let result = try await run(command.clientCommand, readOnly: false, label: "Key Check")
        guard !result.cancelled, result.status == 0 else { throw BWMError.unavailable("The key check did not complete.") }
        return IClassKeyCheckParser.parse(result.output, expectedCSN: expectedCSN, command: command)
    }
    func refreshBattery() {
        guard supportsCommands, !mock, operation == nil else { return }
        Task { do { let response = try await run("hw status", readOnly: true, label: "Refresh Details"); if response.status == 0 && !response.cancelled { battery = BWMOutputParser.status(response.output) } } catch { self.error = error.localizedDescription } }
    }
    func refreshWiFiStatus() {
        guard supportsCommands, transport == .ble, !mock, operation == nil else { return }
        Task {
            do {
                let result = try await run(BWMCommand.wifiStatus.input(), readOnly: true, label: "Wi-Fi Status")
                if result.status == 0 && !result.cancelled { wifiStatus = BWMOutputParser.wifi(result.output, port: wifiStatus.port) }
                else { error = "Could not read the BWM Wi-Fi status. Check the BLE connection." }
            } catch { self.error = error.localizedDescription }
        }
    }
    func configureWiFi(ssid: String, password: String, port: Int) {
        guard supportsCommands, transport == .ble, !mock, operation == nil, (1...65535).contains(port) else {
            error = "Connect to a verified PM5 over BLE and choose a valid port before setting up Wi-Fi."
            return
        }
        Task {
            do {
                let config = BWMWiFiConfiguration(ssid: ssid, password: password, port: UInt16(port), hostname: "Proxmark5")
                let result = try await run(BWMCommand.join(config).input(), readOnly: false, label: "Wi-Fi Setup", redacting: password)
                wifiStatus = BWMOutputParser.wifi(result.output, port: config.port)
                if result.status != 0 || result.cancelled { error = "Wi-Fi setup did not complete. Check the network details and try Refresh Status." }
            } catch { self.error = error.localizedDescription }
        }
    }
    func startEmulation(_ card: SavedCard, image: IClassImage? = nil) {
        if mock { startMockEmulation(card); return }
        guard supportsCommands, operation == nil, emulation != .active,
              let command = EmulationCompatibility.command(for: card, image: image),
              profile?.capabilities.contains(command.requiredCapability) == true else { error = "This reader and saved payload do not support emulation."; return }
        Task {
            workflow = "Emulate"
            defer { workflow = nil }
            do {
                if let image = command.image {
                    let package = try MobileEmulationImage(image: image)
                    defer { package.remove() }
                    let loaded = try await run(package.loadCommand, readOnly: false, label: "Emulate")
                    guard loaded.status == 0, !loaded.cancelled,
                          loaded.output.contains("uploaded 256 bytes to emulator memory") else { error = "The complete card image was not loaded. Emulation was not started."; return }
                }
                let result = try await run(command.clientCommand, readOnly: false, label: "Emulate")
                guard result.status == 0, !result.cancelled else { return }
                emulation = .active
            } catch { emulation = .idle; self.error = error.localizedDescription }
        }
    }
}
