import Foundation
import Observation

struct TerminalOutputEvent {
    let date: Date
    let text: String
}

enum ConnectionClientRoute: String, CaseIterable, Hashable {
    case proxmark5 = "Proxmark5"
    case proxmark3 = "Proxmark3"
    case iCopyXFlash = "iCopy-X Flash (PC Mode)"

    var displayName: String {
        self == .iCopyXFlash ? "iCopy-X (PC Mode)" : rawValue
    }

    var expectedFamily: PhysicalDeviceFamily {
        switch self {
        case .proxmark5: .proxmark5
        case .proxmark3: .proxmark3
        case .iCopyXFlash: .iCopyX
        }
    }
}

enum ConnectionCapabilityError: LocalizedError {
    case terminalUnavailable

    var errorDescription: String? {
        switch self {
        case .terminalUnavailable: "Terminal is unavailable for this device profile. Use supported Scan actions."
        }
    }
}

enum WiFiConnectionFailure {
    static func message(for detail: String, evidence: String = "") -> String {
        let value = (detail + " " + evidence).lowercased()
        if value.contains("refused") { return "The BWM refused the Wi-Fi connection. Check that its Wi-Fi service is running, then reconnect." }
        if value.contains("unreachable") || value.contains("no route") { return "The BWM address cannot be reached. Check the address and that the Mac and BWM are on the same network." }
        if value.contains("timed out") || value.contains("timeout") { return "The BWM did not respond over Wi-Fi. Check its power and network, then try again." }
        if value.contains("closed") || value.contains("exited") || value.contains("disconnected") { return "The Wi-Fi reader connection closed. Check the BWM network and reconnect." }
        return detail
    }
}

@MainActor
@Observable
final class ConnectionModel {
    let usbCharging: USBChargingController
    private(set) var intentionalDisconnecting = false
    private var managedBWM = false
    let bwm: BWMController
    let bluetooth = BWMNativeBluetooth()
    private let wirelessBridge = BWMLoopbackBridge()
    private let transportPreferences: UserDefaults?
    var selectedTransport = ConnectionTransport.usb {
        didSet {
            transportPreferences?.set(selectedTransport.rawValue, forKey: "pm5TransportPreference")
            if selectedConnection != selectedTransport { selectedConnection = selectedTransport }
        }
    }
    var selectedConnection: ConnectionTransport? {
        didSet {
            if let selectedConnection, selectedTransport != selectedConnection { selectedTransport = selectedConnection }
        }
    }
    var wifiAddress = ""
    private(set) var recentWiFiHosts: [String] = []
    static let bwmWiFiPort: UInt16 = 7777
    private(set) var connectionFailure: ConnectionFailureEvidence?
    private var compatibilityRetry: Task<Void, Never>?
    private var attemptedClients = Set<String>()
    private let clientRegistry: ReaderClientRegistry?
    var selectedPeripheral: UUID?

    func bluetoothDisplayName(_ peripheral: BWMPeripheral) -> String {
        let aliases = transportPreferences?.dictionary(forKey: "pm5BluetoothLocalAliases") as? [String: String] ?? [:]
        return aliases[peripheral.id.uuidString].map { $0 + " · " + peripheral.selectionLabel } ?? peripheral.selectionLabel
    }

    func setLocalBluetoothAlias(_ name: String, for id: UUID) {
        var aliases = transportPreferences?.dictionary(forKey: "pm5BluetoothLocalAliases") as? [String: String] ?? [:]
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        aliases[id.uuidString] = value.isEmpty ? nil : value
        transportPreferences?.set(aliases, forKey: "pm5BluetoothLocalAliases")
    }
    private(set) var wirelessPreparing = false
    private var wirelessTask: Task<Void, Never>?
    private var wirelessEndpoint: ConnectionEndpoint?
    private var expectedWirelessUID: String?
    private(set) var bwmActive = false
    private var bwmCommand: BWMCommand?
    private var bwmOutput = ""
    private var bwmContinuation: CheckedContinuation<String, Error>?
    private var bwmTimeout: Task<Void, Never>?
    var selectedAddress = ""
    var selectedRoute: ConnectionClientRoute?
    private(set) var activeRoute: ConnectionClientRoute?
    private(set) var endpoints: [ConnectionEndpoint] = []
    private(set) var activeEndpoint: ConnectionEndpoint?
    private(set) var activeCommand: DeviceCommand?
    private(set) var terminalCommandActive = false
    private(set) var emulationState = EmulationState.idle
    private(set) var emulationMessage: String?
    private(set) var securityActive = false
    private(set) var recoveryActive = false
    private(set) var recoveryOutput = ""
    private var recoveryCommand: RecoveryCommand?
    private var recoveryIdentifier: String?
    private var recoveryCancelled = false
    private var recoveryContinuation: CheckedContinuation<RecoveryResult, Error>?
    private(set) var protectedReadActive = false
    private(set) var protectedReadOutput = ""
    private var protectedReadCommand: ProtectedReadCommand?
    private var protectedReadContinuation: CheckedContinuation<ProtectedReadResult, Error>?
    private(set) var t5577Active = false
    private var t5577Output = ""
    private var t5577Continuation: CheckedContinuation<String, Error>?
    private var comparisonContinuation: CheckedContinuation<Void, Error>?
    private var comparisonCommand: DeviceCommand?
    private(set) var deepCaptureActive = false
    private(set) var deepCaptureOutput = ""
    private var deepCaptureContinuation: CheckedContinuation<DeepCapture?, Error>?
    private var deepCaptureExpectedCSN: String?
    private var deepCaptureFamily: PhysicalDeviceFamily?
    private var deepCaptureCommand: IClassCaptureCommand?
    private(set) var securityOutput = ""
    private(set) var securityResult: SecurityCheckResult?
    var onSecurityResult: ((SecurityCheckResult) -> Void)?
    private var securityCommand: SecurityCommand?
    private var securityExpectedCSN: String?
    private(set) var scanOutput = ""
    private(set) var scanResult: ScanResult?
    private var operationCancellationRequested = false
    private(set) var operationReconnecting = false
    private var operationRestartTask: Task<Void, Never>?
    private var activeT5577Risk: CommandRisk?

    var canStopReadOperation: Bool {
        !operationReconnecting && (activeCommand?.category == .cardInfo || protectedReadActive || deepCaptureActive || (t5577Active && activeT5577Risk == .readOnly))
    }
    private(set) var scanStatus = "Ready"
    private(set) var terminalPaneOutput = ""
    private var terminalPaneEvents: [TerminalOutputEvent] = []
    private(set) var status = ConnectionStatus.disconnected
    private(set) var deviceProfile: DeviceProfile?
    var operationProfile: DeviceOperationProfile? { DeviceOperationProfiles.profile(for: deviceProfile) }
    private(set) var output = ""
    private(set) var outputEvents: [TerminalOutputEvent] = []
    private(set) var lastTerminalCommand = ""
    private(set) var lastTerminalOutput = ""
    private(set) var terminalCompletionCount = 0
    var lastTerminalTranscript: String { TerminalTranscript.format(command: lastTerminalCommand, output: lastTerminalOutput) }
    var onTerminalCommandCompleted: ((String, String) -> Void)?
    private(set) var errorMessage: String?
    private(set) var protocolMismatchDetected = false
    private(set) var firmwareOperationActive = false
    var readOnlyMode = true
    let cardRead = IClassReadState()
    let basicRead = BasicReadState()
    let hidRead = HIDProxReadState()
    var onActivity: ((DeviceProfile, DeviceActivityKind) -> Void)?
    private let transport: any DeviceTransport
    private var clientURL: URL?
    private var activeClientMatchesPackage = false
    private let bundledClientURL: URL?
    private var pm5ClientURL: URL?
    private var terminalReviewedCommands = Set<String>()
    private var terminalReviewTask: Task<Void, Never>?
    private var reviewedExecutableHash: String?
    private var automaticallyConnect: Bool
    private var automaticallyDiscover = true
    private var parser = DeviceOutputParser()
    private var outputSensitivity = CommandOutputSensitivity.ordinary
    private(set) var deviceOutput = ""
    private var connectionTimeout: Task<Void, Never>?
    private var attemptedAutomaticDevices = Set<String>()

    var isActive: Bool { status == .connecting || status == .connected }

    var activeClientVersion: String? {
        guard status == .connected, activeClientMatchesRoute else { return nil }
        return deviceProfile?.firmware.clientVersion
    }

    var verifiedPackagedClient: PackagedClientIdentity? {
        guard activeClientMatchesPackage, !clientIdentityMismatch else { return nil }
        return PackagedClientIdentity.bundled
    }

    var clientIdentityMismatch: Bool {
        guard status == .connected, activeClientMatchesPackage,
              let package = PackagedClientIdentity.bundled else { return false }
        return !package.matches(runtimeVersion: activeClientVersion)
    }

    var activeClientCapabilitiesVersion: Int? {
        if clientIdentityMismatch { return nil }
        if activeClientMatchesPackage { return PackagedClientIdentity.bundled?.capabilitiesVersion }
        if let clientURL, let package = PackagedClientIdentity.bundled, PackagedClientIdentity.hash(of: clientURL) == package.executableSHA256 { return package.capabilitiesVersion }
        guard let clientURL, let prepared = clientRegistry?.preparedClients().first(where: {
            $0.executable.standardizedFileURL == clientURL.standardizedFileURL
        }), status != .connected || deviceProfile.map({ ReaderClientRegistry.matches($0, client: prepared) }) == true else { return nil }
        return prepared.manifest.capabilitiesVersion
    }

    var firmwareCapabilitiesVersion: Int? {
        guard let profile = deviceProfile, status == .connected, !protocolMismatchDetected else { return nil }
        if let prepared = clientRegistry?.preparedClients().first(where: {
            $0.executable.standardizedFileURL == clientURL?.standardizedFileURL && ReaderClientRegistry.matches(profile, client: $0)
        }) { return prepared.manifest.capabilitiesVersion }
        guard let package = verifiedPackagedClient, package.matches(runtimeVersion: profile.firmware.version) else { return nil }
        return package.capabilitiesVersion
    }

    var clientIdentityDisplay: String {
        guard let package = PackagedClientIdentity.bundled else { return "Client package missing or invalid" }
        if clientIdentityMismatch { return "Client identity mismatch" }
        if status == .connected && !activeClientMatchesPackage {
            return activeClientVersion.map { FirmwareIdentityPresentation(raw: $0).displayName + (activeClientCapabilitiesVersion.map { " · r\($0)" } ?? "") } ?? "Active client unverified"
        }
        if let clientURL, clientURL != bundledClientURL,
           let data = try? Data(contentsOf: clientURL.deletingLastPathComponent().appending(path: "client-manifest.json")),
           let manifest = try? JSONDecoder().decode(PreparedFirmwareClientManifest.self, from: data),
           let candidate = ReaderClientRegistry.candidate(manifest) {
            return FirmwareIdentityPresentation(raw: candidate.description).displayName + (activeClientCapabilitiesVersion.map { " · r\($0)" } ?? "")
        }
        return package.compactName
    }

    func isUsingClient(_ executable: URL) -> Bool {
        isActive && clientURL?.standardizedFileURL.path == executable.standardizedFileURL.path
    }

    var canExecute: Bool { idleSession && !usbCharging.working && !intentionalDisconnecting }
    var idleSession: Bool { status == .connected && operationProfile?.permits(.scan) == true && activeCommand == nil && !terminalCommandActive && !securityActive && !recoveryActive && !protectedReadActive && !deepCaptureActive && !t5577Active && !firmwareOperationActive && !bwmActive && emulationState == .idle }
    var canCompareLive: Bool { canExecute && operationProfile?.permits(.compare) == true }
    var canUseTerminal: Bool { canExecute && operationProfile?.permits(.terminal) == true }
    var canUseKeys: Bool {
        ReadOnlyCapability.permits(.keyCheck, readOnly: readOnlyMode) &&
            canExecute && operationProfile?.permits(.keys) == true &&
            ordinaryTransportAvailable && activeClientMatchesRoute
    }
    var canProtectedRead: Bool {
        guard canUseKeys, operationProfile?.permits(.protectedRead) == true,
              let scan = scanResult, let information = cardRead.result else { return false }
        return scan.detection == .detected && scan.technology == "iCLASS / PicoPass" &&
            scan.primaryIdentifier != nil && scan.primaryIdentifier == information.csn
    }
    var canWriteT5577: Bool {
        canExecute && operationProfile?.permits(.controlledWrite) == true &&
            activeEndpoint?.transport == .usb && activeRoute?.expectedFamily == operationProfile?.family &&
            activeClientMatchesRoute
    }

    private var ordinaryTransportAvailable: Bool {
        activeEndpoint?.transport == .usb || (deviceProfile?.hardware.isProxmark5 == true &&
            (activeEndpoint?.transport == .ble || activeEndpoint?.transport == .wifi) && !protocolMismatchDetected)
    }

    private var activeClientMatchesRoute: Bool {
        guard let activeRoute, let clientURL else { return false }
        let expected: URL?
        switch activeRoute {
        case .proxmark5: expected = pm5ClientURL
        case .proxmark3, .iCopyXFlash: expected = bundledClientURL
        }
        return expected?.standardizedFileURL == clientURL.standardizedFileURL
    }

    var scanUnavailableReason: String? {
        guard status == .connected, operationProfile?.permits(.scan) != true else { return nil }
        return "Scan is unavailable until this device is positively identified with a supported client."
    }

    private var selectedReadCommand: DeviceCommand? {
        guard scanResult?.detection == .detected, scanResult?.primaryIdentifier != nil,
              deviceProfile?.capabilities.contains(.cardInformation) == true else { return nil }
        switch scanResult?.technology {
        case "iCLASS / PicoPass": return .iclassInfo
        case "ISO 14443-A": return .iso14443AInfo
        case "EM410x": return .em410xReader
        default: return nil
        }
    }

    var canReadCard: Bool {
        canExecute && operationProfile?.permits(.read) == true && (selectedReadCommand != nil ||
                       (scanResult?.technology == "HID Prox" && scanResult?.chipset == "T55xx" &&
                        scanResult?.observedCredential?.contains(where: { $0 != "0" }) == true &&
                        operationProfile?.permits(.read) == true &&
                        ordinaryTransportAvailable))
    }

    func readCard() {
        if scanResult?.technology == "HID Prox" {
            guard canReadCard else { return }
            Task { await readHIDProxCard() }
            return
        }
        guard let selectedReadCommand else { return }
        execute(selectedReadCommand)
    }

    private func readHIDProxCard() async {
        guard let scan = scanResult, canExecute else { return }
        hidRead.begin()
        do {
            let detect = try await executeT5577(.detect)
            let dump = try await executeT5577(.dump)
            let validationOutput = try await executeT5577(.verifyCredential)
            guard scanResult?.rawOutput == scan.rawOutput,
                  scanResult?.observedCredential == scan.observedCredential else {
                hidRead.fail("Card changed. Scan again.")
                return
            }
            let validation = ScanResultParser.parse(validationOutput, command: .lfSearch)
            guard validation?.technology == "HID Prox",
                  validation?.observedCredential == scan.observedCredential else {
                hidRead.fail("Credential changed. Scan again.")
                return
            }
            let snapshot = try T5577SnapshotParser.parse(detect: detect, dump: dump)
            let information = try HIDProxCardInfo(scan: scan, snapshot: snapshot,
                                                  validationOutput: validationOutput)
            hidRead.complete(information)
            if let deviceProfile { onActivity?(deviceProfile, .readCard) }
        } catch {
            hidRead.fail(error.localizedDescription)
        }
    }

    init(
        transport: (any DeviceTransport)? = nil,
        clientURL: URL? = ClientLocation.bundledURL,
        initialRoute: ConnectionClientRoute? = .proxmark5,
        automaticallyConnect: Bool = true,
        automaticallyDiscover: Bool = true,
        bwmStore: BWMFirmwareStore? = nil,
        transportPreferences: UserDefaults? = nil,
        pauseChargingOnUSB: Bool = false,
        chargingTimeout: Duration = .seconds(5),
        clientRegistry: ReaderClientRegistry? = nil
    ) {
        self.transportPreferences = transportPreferences
        recentWiFiHosts = (transportPreferences?.stringArray(forKey: "recentBWMWiFiHosts") ?? [])
            .filter(ConnectionEndpoint.validNetworkHost)
            .prefix(5)
            .map { $0 }
        usbCharging = USBChargingController(enabled: pauseChargingOnUSB, timeout: chargingTimeout)
        bwm = BWMController(store: bwmStore)
        let transport = transport ?? ClientProcess()
        self.transport = transport
        self.clientRegistry = clientRegistry ?? (transport is ClientProcess && !AutomaticConnectionPolicy.isAutomatedTestHost ? .applicationSupport : nil)
        self.clientURL = clientURL
        self.bundledClientURL = clientURL
        self.pm5ClientURL = clientURL
        self.selectedRoute = initialRoute
        self.automaticallyConnect = automaticallyConnect
        self.automaticallyDiscover = automaticallyDiscover
        transport.onOutput = { [weak self] data in self?.receive(data) }
        transport.onExit = { [weak self] code in
            guard let self else { return }
            drainOutputTail()
            if protocolMismatchDetected {
                if retryCompatibleClient() { return }
                fail("The reader and client use different protocol versions. Prepare a matching Client in Device → Firmware. Show Raw Output for details.")
            } else if status == .connecting, output.contains("ERROR: cannot communicate with the Proxmark3") {
                fail("The client could not complete reader identification over \(activeEndpoint?.transport.rawValue ?? "the selected connection"). Show Raw Output for details.")
            } else {
                fail("Client exited (\(code)).")
            }
        }
        transport.onCommandCompleted = { [weak self] in self?.commandCompleted() }
        transport.onFailure = { [weak self] message in self?.fail(message) }
        transport.onEmulationStarted = { [weak self] in self?.emulationStarted() }
        bwm.connection = self
        usbCharging.connection = self
        bluetooth.onFailure = { [weak self] message in
            guard let self, activeEndpoint?.transport == .ble || wirelessPreparing else { return }
            fail(message)
        }
        wirelessBridge.onFailure = { [weak self] message in
            guard let self, activeEndpoint?.transport == .ble else { return }
            fail(message)
        }
        wirelessBridge.onBytes = { [weak self] data in try self?.bluetooth.write(data) }
        bluetooth.onBytes = { [weak self] data in
            do { try self?.wirelessBridge.acceptPeripheralBytes(data) }
            catch { self?.fail("Bluetooth receive buffer exceeded its limit.") }
        }
        updateEndpoints(allowAutomaticRetry: automaticallyDiscover)
    }

    func refreshEndpoints(allowAutomaticRetry: Bool = true) {
        updateEndpoints(allowAutomaticRetry: allowAutomaticRetry)
    }

    func configureDiscovery(enabled: Bool, automaticConnection: Bool) {
        automaticallyDiscover = enabled
        automaticallyConnect = automaticConnection
        if enabled { updateEndpoints(allowAutomaticRetry: automaticConnection) }
    }

    func monitorEndpoints() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            if automaticallyDiscover { refreshEndpoints(allowAutomaticRetry: false) }
        }
    }

    private func updateEndpoints(allowAutomaticRetry: Bool) {
        endpoints = SerialPorts.logicalEndpoints(transport.availableEndpoints())
        let usbEndpoints = endpoints.filter { $0.transport == .usb }
        let present = Set(usbEndpoints.map { SerialPorts.deviceIdentifier(for: $0.address) })
        attemptedAutomaticDevices.formIntersection(present)
        guard !firmwareOperationActive, !wirelessPreparing else { return }
        if let activeEndpoint, activeEndpoint.transport == .usb,
           !present.contains(SerialPorts.deviceIdentifier(for: activeEndpoint.address)) {
            let attempted = attemptedAutomaticDevices
            disconnect()
            attemptedAutomaticDevices = attempted
        }
        guard !isActive, !intentionalDisconnecting else { return }
        guard selectedConnection == nil || selectedConnection == .usb else { return }
        if usbEndpoints.isEmpty, let simulated = endpoints.first(where: { $0.transport == .simulated }) {
            selectedAddress = simulated.address
            return
        }
        if usbEndpoints.isEmpty {
            selectedAddress = ""
            selectedRoute = nil
            selectedConnection = nil
            return
        }
        if !usbEndpoints.contains(where: { $0.address == selectedAddress }) {
            selectedAddress = usbEndpoints[0].address
        }
        if selectedRoute != nil { selectedConnection = .usb }
        guard automaticallyConnect else { return }
        if allowAutomaticRetry { attemptedAutomaticDevices.removeAll() }
        guard let endpoint = usbEndpoints.first(where: {
            !attemptedAutomaticDevices.contains(SerialPorts.deviceIdentifier(for: $0.address))
        }) else { return }
        attemptedAutomaticDevices.insert(SerialPorts.deviceIdentifier(for: endpoint.address))
        selectedAddress = endpoint.address
        selectedRoute = nil
        selectedConnection = .usb
        attemptedClients.removeAll()
        let serial = usbSerial(address: endpoint.address)
        if let registry = clientRegistry, registry.bindings().contains(where: { $0.usbSerial == serial && serial != nil }), registry.boundClient(serial: serial) == nil {
            fail("The matching Client is missing or failed verification. Prepare it in Device → Firmware.")
            return
        }
        connectUsing(clientRegistry?.boundClient(serial: serial)?.executable ?? bundledClientURL, address: endpoint.address, route: nil)
    }

    var connectedDeviceName: String? {
        deviceProfile?.hardware.displayName
    }

    var connectedFirmwareName: String? {
        deviceProfile?.publicFirmwareName
    }

    var canConnect: Bool {
        !isActive && !firmwareOperationActive && !wirelessPreparing && !intentionalDisconnecting &&
            (selectedTransport == .usb ? endpoints.contains(where: { $0.address == selectedAddress && ($0.transport == .usb || selectedRoute != nil) }) :
             selectedRoute == .proxmark5 && (selectedTransport == .ble ? selectedPeripheral != nil : manualWiFiEndpoint != nil))
    }

    var canSwitchEndpoint: Bool {
        canExecute && activeEndpoint?.address != selectedAddress &&
        endpoints.contains(where: { $0.address == selectedAddress })
    }

    func switchEndpoint() {
        guard canSwitchEndpoint else { return }
        let address = selectedAddress
        if usbCharging.restoreNeeded || usbCharging.working {
            Task {
                await disconnectIntentionally()
                selectedAddress = address
                selectedTransport = .usb
                connect()
            }
        } else {
            disconnect()
            selectedAddress = address
            selectedTransport = .usb
            connect()
        }
    }

    func connect() {
        guard !firmwareOperationActive else { return }
        attemptedClients.removeAll()
        if selectedRoute == .proxmark5, selectedTransport == .usb,
           let registry = clientRegistry, let serial = usbSerial(address: selectedAddress),
           registry.bindings().contains(where: { $0.usbSerial == serial && $0.family == .proxmark5 }),
           registry.boundClient(serial: serial) == nil {
            fail("The matching PM5 client is missing or unverified. Prepare the Client in Device → Firmware.")
            return
        }
        if selectedRoute == .proxmark5, let client = clientRegistry?.boundClient(serial: usbSerial(address: selectedAddress)) ?? clientRegistry?.preparedClients().first { pm5ClientURL = client.executable }
        if selectedTransport != .usb, selectedConnection != nil {
            guard selectedRoute == .proxmark5 else { return }
            connectWireless(executable: pm5ClientURL)
        } else {
            let executable = selectedRoute == .proxmark5 ? pm5ClientURL : bundledClientURL
            selectedConnection = .usb
            connectUsing(executable, address: selectedAddress, route: selectedRoute)
        }
    }

    func reserveForFirmware() -> (DeviceProfile, ConnectionEndpoint)? {
        guard canExecute, let profile = deviceProfile, profile.isFirmwareManagementEligible,
              let endpoint = activeEndpoint, endpoint.transport == .usb else { return nil }
        firmwareOperationActive = true
        disconnect()
        return (profile, endpoint)
    }

    func reserveForFirmwareVerification() -> Bool {
        guard !firmwareOperationActive, !wirelessPreparing, !isActive || canExecute else { return false }
        firmwareOperationActive = true
        disconnect()
        return true
    }

    func releaseFirmwareReservation() {
        firmwareOperationActive = false
        if status == .connected { usbCharging.connected() }
    }

    func closeFirmwareVerificationSession() async throws {
        guard firmwareOperationActive else { throw FirmwareWorkflowError.gateNotSatisfied }
        disconnect()
        try await transport.waitUntilDisconnected()
    }

    func awaitFirmwareSessionClosure() async throws {
        guard firmwareOperationActive else { throw FirmwareWorkflowError.gateNotSatisfied }
        try await transport.waitUntilDisconnected()
    }

    func connectForFirmwareVerification(executable: URL, endpoint: ConnectionEndpoint) async throws {
        guard firmwareOperationActive, !isActive else { throw FirmwareWorkflowError.gateNotSatisfied }
        try await transport.waitUntilDisconnected()
        guard firmwareOperationActive, transport.availableEndpoints().contains(endpoint) else { return }
        pm5ClientURL = executable
        selectedRoute = .proxmark5
        selectedAddress = endpoint.address
        selectedConnection = .usb
        connectUsing(executable, address: endpoint.address, route: .proxmark5)
    }

    private func connectUsing(_ executable: URL?, address: String, route: ConnectionClientRoute?) {
        guard !isActive else { return }
        errorMessage = nil
        connectionFailure = nil
        attemptedClients.insert(executable?.standardizedFileURL.path ?? "")
        protocolMismatchDetected = false
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
            fail("The \(route?.rawValue ?? "Reader") client is unavailable. Reinstall ProxCmd_.")
            return
        }
        guard let endpoint = (transport.availableEndpoints() + [wirelessEndpoint].compactMap { $0 }).first(where: { $0.address == address }) else {
            fail("Select a connection port.")
            return
        }
        parser = DeviceOutputParser()
        outputSensitivity = .ordinary
        if !operationReconnecting { deviceProfile = nil }
        deviceOutput = ""
        output = ""
        outputEvents = []
        status = .connecting
        activeEndpoint = endpoint
        activeRoute = route
        clientURL = executable
        activeClientMatchesPackage = PackagedClientIdentity.bundled.map {
            PackagedClientIdentity.hash(of: executable) == $0.executableSHA256
        } ?? false
        terminalReviewTask?.cancel()
        terminalReviewedCommands = []
        reviewedExecutableHash = nil
        if transport is ClientProcess {
            terminalReviewTask = Task { [weak self] in
                let hash = PackagedClientIdentity.hash(of: executable)
                let reviewed = await TerminalSourceReview.verifiedCommands(for: executable)
                guard !Task.isCancelled, let self, clientURL == executable,
                      PackagedClientIdentity.hash(of: executable) == hash else { return }
                terminalReviewedCommands = reviewed
                reviewedExecutableHash = hash
            }
        }
        activeCommand = .version
        do {
            try transport.connect(executable: executable, endpoint: endpoint)
            try transport.send(.version)
            startResponseTimeout()
        } catch {
            fail(error.localizedDescription)
        }
    }

    func refreshDevice() { execute(.version) }

    func execute(_ command: DeviceCommand) {
        guard canExecute, command.risk == .readOnly else { return }
        if command.category == .scan && operationProfile?.permits(.scan) != true { return }
        if command.category == .cardInfo && operationProfile?.permits(.read) != true { return }
        guard command.category != .cardInfo || (canReadCard && command == selectedReadCommand) else { return }
        errorMessage = nil
        operationCancellationRequested = false
        activeCommand = command
        if command == .iclassInfo { cardRead.begin() }
        if command == .iso14443AInfo || command == .em410xReader { basicRead.begin() }
        if command == .version {
            status = .connecting
            deviceOutput = ""
        }
        if command.category == .scan {
            cardRead.reset()
            basicRead.reset()
            hidRead.reset()
            securityResult = nil
            securityOutput = ""
            scanOutput = ""
            scanResult = nil
            scanStatus = "Running " + command.displayName
        }
        do {
            beginOutput(.ordinary)
            try transport.send(command)
            startResponseTimeout()
        } catch { fail(error.localizedDescription) }
    }

    func executeForComparison(_ command: DeviceCommand) async throws {
        guard canExecute, command.category == .scan || command.category == .cardInfo,
              operationProfile?.permits(.compare) == true,
              command.risk == .readOnly else { throw CocoaError(.featureUnsupported) }
        if command.category == .cardInfo {
            guard canReadCard else { throw CocoaError(.featureUnsupported) }
        }
        try await withCheckedThrowingContinuation { continuation in
            comparisonContinuation = continuation
            comparisonCommand = command
            execute(command)
            if activeCommand != command, comparisonContinuation != nil {
                comparisonContinuation = nil
                comparisonCommand = nil
                continuation.resume(throwing: CocoaError(.featureUnsupported))
            }
        }
    }

    func readHIDForComparison() async throws {
        guard canReadCard, scanResult?.technology == "HID Prox" else {
            throw CocoaError(.featureUnsupported)
        }
        await readHIDProxCard()
        if let message = hidRead.message { throw NSError(domain: "ProxCmd.Compare", code: 1,
                                                        userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    func readCardForComparison() async throws {
        if scanResult?.technology == "HID Prox" {
            try await readHIDForComparison()
        } else {
            guard let command = selectedReadCommand else { throw CocoaError(.featureUnsupported) }
            try await executeForComparison(command)
        }
    }

    func executeTerminal(_ input: String) throws {
        let proof: Set<String>?
        if transport is ClientProcess {
            proof = clientURL.flatMap { PackagedClientIdentity.hash(of: $0) } == reviewedExecutableHash ? terminalReviewedCommands : []
        } else { proof = nil }
        let command = try TerminalCommandPolicy.validate(input, readOnly: readOnlyMode, reviewedCommands: proof)
        if activeEndpoint?.transport != .usb && !BWMTransportPolicy.permits(command) {
            throw BWMError.unavailable("This realtime streaming operation requires USB.")
        }
        guard canUseTerminal else { throw ConnectionCapabilityError.terminalUnavailable }
        terminalCommandActive = true
        lastTerminalCommand = command
        lastTerminalOutput = ""
        do {
            beginOutput(.ordinary)
            try transport.sendTerminal(command)
        } catch {
            appendOutput(error.localizedDescription + "\n")
            lastTerminalOutput += error.localizedDescription + "\n"
            finishTerminal()
            throw error
        }
    }

    private func finishTerminal() {
        guard terminalCommandActive else { return }
        terminalCommandActive = false
        terminalCompletionCount += 1
        connectionTimeout?.cancel()
        onTerminalCommandCompleted?(lastTerminalCommand, lastTerminalOutput)
    }

    func executeT5577(_ command: T5577Command) async throws -> String {
        guard command.risk == .write ? canWriteT5577 :
                (canExecute && operationProfile?.permits(.read) == true &&
                 ordinaryTransportAvailable && activeClientMatchesRoute) else {
            throw ControlledWriteError.disconnected
        }
        guard ReadOnlyCapability.permits(command.risk, readOnly: readOnlyMode) else {
            throw ControlledWriteError.readOnly
        }
        t5577Active = true
        activeT5577Risk = command.risk
        t5577Output = ""
        return try await withCheckedThrowingContinuation { continuation in
            t5577Continuation = continuation
            do {
                beginOutput(.ordinary)
            try transport.sendT5577(command)
                startResponseTimeout()
            } catch {
                t5577Active = false
                t5577Continuation = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func executeCredentialWrite(_ command: CredentialWriteCommand) async throws -> String {
        guard command.risk == .write ? canWriteT5577 :
                (canExecute && operationProfile?.permits(.read) == true &&
                 ordinaryTransportAvailable && activeClientMatchesRoute) else {
            throw ControlledWriteError.disconnected
        }
        guard ReadOnlyCapability.permits(command.risk, readOnly: readOnlyMode) else {
            throw ControlledWriteError.readOnly
        }
        t5577Active = true
        activeT5577Risk = command.risk
        t5577Output = ""
        return try await withCheckedThrowingContinuation { continuation in
            t5577Continuation = continuation
            do {
                beginOutput(.ordinary)
            try transport.sendCredentialWrite(command)
                startResponseTimeout()
            } catch {
                t5577Active = false
                t5577Continuation = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func runSecurityCheck(_ command: SecurityCommand, expectedCSN: String) throws {
        guard canUseKeys, deviceProfile?.capabilities.contains(.iclassKeyCheck) == true,
              scanResult?.detection == .detected,
              scanResult?.technology == "iCLASS / PicoPass",
              scanResult?.primaryIdentifier == expectedCSN,
              cardRead.result?.csn == expectedCSN,
              cardRead.message == nil else { throw CocoaError(.featureUnsupported) }
        securityActive = true
        securityCommand = command
        securityExpectedCSN = expectedCSN
        securityOutput = ""
        securityResult = nil
        do {
            beginOutput(command.outputSensitivity)
            try transport.sendSecurity(command)
            startResponseTimeout()
        } catch {
            securityActive = false
            securityCommand = nil
            securityExpectedCSN = nil
            throw SensitiveOperationError.interrupted
        }
    }

    func executeRecovery(_ command: RecoveryCommand) async throws -> RecoveryResult {
        guard canUseKeys,
              let scan = scanResult, scan.detection == .detected,
              RecoveryCapabilityRegistry.matches(command.method, technology: scan.technology),
              scan.primaryIdentifier != nil,
              command.risk == .activeSecurity else { throw RecoveryCommandError.unsupportedCard }
        recoveryActive = true
        recoveryCommand = command
        recoveryIdentifier = scan.primaryIdentifier
        recoveryCancelled = false
        recoveryOutput = ""
        return try await withCheckedThrowingContinuation { continuation in
            recoveryContinuation = continuation
            do {
                beginOutput(command.outputSensitivity)
            try transport.sendRecovery(command)
                startResponseTimeout()
            } catch {
                recoveryActive = false
                recoveryCommand = nil
                recoveryIdentifier = nil
                recoveryContinuation = nil
                continuation.resume(throwing: SensitiveOperationError.interrupted)
            }
        }
    }

    func executeProtectedRead(_ command: ProtectedReadCommand) async throws -> ProtectedReadResult {
        guard canProtectedRead,
              scanResult?.primaryIdentifier == command.expectedCSN,
              cardRead.result?.csn == command.expectedCSN,
              command.risk == .readOnly else { throw ProtectedReadError.changedCard }
        protectedReadActive = true
        protectedReadOutput = ""
        protectedReadCommand = command
        return try await withCheckedThrowingContinuation { continuation in
            protectedReadContinuation = continuation
            do {
                beginOutput(command.outputSensitivity)
            try transport.sendProtectedRead(command)
                startResponseTimeout()
            } catch {
                protectedReadActive = false
                protectedReadCommand = nil
                protectedReadContinuation = nil
                continuation.resume(throwing: SensitiveOperationError.interrupted)
            }
        }
    }

    func captureIClassData() async throws -> DeepCapture? {
        guard canExecute,
              DeepCaptureAvailability.canCapture(scan: scanResult, read: cardRead.result,
                                                 profile: operationProfile),
              let expectedCSN = scanResult?.primaryIdentifier,
              let family = operationProfile?.family,
              let information = cardRead.result,
              cardRead.message == nil else { throw CocoaError(.featureUnsupported) }
        let directory = FileManager.default.temporaryDirectory.appending(path: "ProxCommand-Capture-" + UUID().uuidString)
        let command = try IClassCaptureCommand(information: information, directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        deepCaptureCommand = command
        deepCaptureActive = true
        deepCaptureOutput = ""
        deepCaptureExpectedCSN = expectedCSN
        deepCaptureFamily = family
        return try await withCheckedThrowingContinuation { continuation in
            deepCaptureContinuation = continuation
            do {
                beginOutput(.ordinary)
            try transport.sendTerminal(command.clientCommand)
                startResponseTimeout()
            } catch {
                deepCaptureActive = false
                deepCaptureContinuation = nil
                deepCaptureExpectedCSN = nil
                deepCaptureFamily = nil
                if let directory = deepCaptureCommand?.directory { try? FileManager.default.removeItem(at: directory) }
                deepCaptureCommand = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func cancelRecovery() -> Bool {
        guard recoveryActive, transport.interruptTerminal() else { return false }
        recoveryCancelled = true
        return true
    }

    func startEmulation(_ command: EmulationCommand) throws {
        let capability: DeviceCapability = command.requiredCapability
        guard canExecute, operationProfile?.permits(.emulate) == true,
              deviceProfile?.capabilities.contains(capability) == true else {
            throw CocoaError(.featureUnsupported)
        }
        emulationState = .starting
        emulationMessage = nil
        do {
            beginOutput(.ordinary)
            try transport.startEmulation(command)
            startEmulationTimeout()
        } catch {
            emulationState = .idle
            throw error
        }
    }

    func stopEmulation() throws {
        guard emulationState == .active || emulationState == .starting else {
            throw CocoaError(.featureUnsupported)
        }
        try transport.stopEmulation()
        emulationState = .stopping
        emulationMessage = "Stopping emulation…"
        startEmulationTimeout()
    }

    private func emulationStarted() {
        guard emulationState == .starting else { return }
        connectionTimeout?.cancel()
        emulationState = .active
        emulationMessage = nil
    }

    private func startEmulationTimeout() {
        connectionTimeout?.cancel()
        connectionTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self,
                  emulationState == .starting || emulationState == .stopping else { return }
            fail("Emulation state could not be confirmed. Check the device.")
        }
    }

    func interruptTerminal() -> Bool {
        guard terminalCommandActive else { return false }
        return transport.interruptTerminal()
    }

    @discardableResult
    func cancelOperation() -> Bool {
        guard !operationReconnecting, !operationCancellationRequested else { return false }
        if activeCommand?.category == .scan || canStopReadOperation {
            return restartReaderAfterStop()
        }
        guard securityActive, transport.interruptOperation() else { return false }
        operationCancellationRequested = true
        connectionTimeout?.cancel()
        return true
    }

    private func restartReaderAfterStop() -> Bool {
        guard status == .connected, let endpoint = activeEndpoint, let executable = clientURL,
              let route = activeRoute, let profile = deviceProfile else { return false }
        operationReconnecting = true
        scanStatus = "Stopping…"
        connectionTimeout?.cancel()
        usbCharging.disconnected()
        drainOutputTail()
        if activeCommand?.category == .cardInfo { cardRead.interrupt(); basicRead.interrupt() }
        activeCommand = nil
        let comparison = comparisonContinuation
        comparisonContinuation = nil
        comparisonCommand = nil
        comparison?.resume(throwing: CancellationError())
        let protectedRead = protectedReadContinuation
        protectedReadContinuation = nil
        protectedReadActive = false
        protectedReadCommand = nil
        protectedRead?.resume(throwing: CancellationError())
        let capture = deepCaptureContinuation
        deepCaptureContinuation = nil
        deepCaptureActive = false
        deepCaptureExpectedCSN = nil
        deepCaptureFamily = nil
        if let directory = deepCaptureCommand?.directory { try? FileManager.default.removeItem(at: directory) }
        deepCaptureCommand = nil
        capture?.resume(throwing: CancellationError())
        let targetRead = t5577Continuation
        t5577Continuation = nil
        t5577Active = false
        activeT5577Risk = nil
        targetRead?.resume(throwing: CancellationError())
        status = .connecting
        transport.disconnect()
        operationRestartTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await transport.waitUntilDisconnected()
                try Task.checkCancellation()
                guard operationReconnecting else { return }
                guard activeEndpoint == endpoint, activeRoute == route, deviceProfile == profile else {
                    throw BWMError.unavailable("The selected reader changed while stopping. Connect it again from Home.")
                }
                status = .disconnected
                scanStatus = "Reconnecting…"
                connectUsing(executable, address: endpoint.address, route: route)
            } catch {
                if !Task.isCancelled { fail("Could not reconnect after stopping: " + error.localizedDescription) }
            }
        }
        return true
    }

    private func commandCompleted() {
        drainOutputTail()
        if operationCancellationRequested {
            operationCancellationRequested = false
            if activeCommand?.category == .scan { scanStatus = "Stopped"; scanResult = nil }
            if activeCommand?.category == .cardInfo { cardRead.interrupt(); basicRead.interrupt() }
            activeCommand = nil
            securityActive = false
            securityCommand = nil
            securityExpectedCSN = nil
            connectionTimeout?.cancel()
            let continuation = comparisonContinuation
            comparisonContinuation = nil
            comparisonCommand = nil
            continuation?.resume(throwing: CancellationError())
            return
        }
        if bwmActive {
            finishBWM()
            return
        }
        if deepCaptureActive {
            let continuation = deepCaptureContinuation
            if let reported = IClassDumpParser.reportedCSN(in: deepCaptureOutput),
               reported != deepCaptureExpectedCSN {
                scanResult = nil
                cardRead.invalidate()
                scanStatus = "Card changed. Run HF Scan again."
            }
            let capture = deepCaptureExpectedCSN.flatMap { identifier in
                deepCaptureFamily.flatMap { family in
                    IClassDumpParser.parse(deepCaptureOutput, expectedCSN: identifier, family: family,
                        imageData: deepCaptureCommand.flatMap { try? Data(contentsOf: $0.imageURL) })
                }
            }
            deepCaptureContinuation = nil
            deepCaptureActive = false
            deepCaptureExpectedCSN = nil
            deepCaptureFamily = nil
            if let directory = deepCaptureCommand?.directory { try? FileManager.default.removeItem(at: directory) }
            deepCaptureCommand = nil
            connectionTimeout?.cancel()
            continuation?.resume(returning: capture)
            return
        }
        if protectedReadActive {
            let rawOutput = protectedReadOutput
            let expectedCSN = protectedReadCommand?.expectedCSN
            let reportedCSNs = ProtectedReadOutputParser.reportedCSNs(in: rawOutput)
            let continuation = protectedReadContinuation
            protectedReadContinuation = nil
            protectedReadCommand = nil
            protectedReadActive = false
            connectionTimeout?.cancel()
            let changedCard = reportedCSNs.contains(where: { $0 != expectedCSN })
            let outcome = changedCard ? ProtectedReadOutcome.cardChanged :
                ProtectedReadOutputParser.outcome(in: rawOutput)
            continuation?.resume(returning: ProtectedReadResult(
                rawOutput: rawOutput,
                associatedCSN: outcome == .complete && reportedCSNs.count == 1 ? reportedCSNs.first : nil,
                outcome: outcome))
            return
        }
        if recoveryActive {
            let result = recoveryCommand.map {
                RecoveryOutputParser.parse(recoveryOutput, command: $0,
                                           expectedIdentifier: recoveryIdentifier,
                                           cancelled: recoveryCancelled)
            }
            let continuation = recoveryContinuation
            recoveryContinuation = nil
            recoveryActive = false
            recoveryCommand = nil
            recoveryIdentifier = nil
            recoveryCancelled = false
            connectionTimeout?.cancel()
            if let result { continuation?.resume(returning: result) }
            return
        }
        if t5577Active {
            let result = t5577Output
            let continuation = t5577Continuation
            t5577Continuation = nil
            t5577Active = false
            t5577Output = ""
            connectionTimeout?.cancel()
            continuation?.resume(returning: result)
            return
        }
        if emulationState != .idle {
            if emulationState == .starting {
                emulationMessage = "Emulation did not start."
            } else {
                emulationMessage = nil
            }
            emulationState = .idle
            connectionTimeout?.cancel()
            return
        }
        if securityActive {
            if let securityCommand, let securityExpectedCSN {
                let result = IClassKeyCheckParser.parse(securityOutput, expectedCSN: securityExpectedCSN,
                                                        command: securityCommand)
                securityResult = result
                if result.outcome == .cardChanged || result.outcome == .unknown {
                    scanResult = nil
                    cardRead.invalidate()
                    scanStatus = "The card could not be confirmed. Scan again."
                }
                onSecurityResult?(result)
            }
            securityActive = false
            securityCommand = nil
            securityExpectedCSN = nil
            connectionTimeout?.cancel()
            return
        }
        if terminalCommandActive {
            finishTerminal()
            return
        }
        guard let command = activeCommand else { return }
        if command.category == .scan {
            scanResult = ScanResultParser.parse(scanOutput, command: command)
            scanStatus = "Finished"
            cardRead.allow(scanResult)
            if let deviceProfile {
                onActivity?(deviceProfile, command == .hfSearch ? .hfScan : .lfScan)
            }
        }
        if command == .iclassInfo {
            cardRead.complete()
            if let csn = cardRead.result?.csn, csn != scanResult?.primaryIdentifier {
                scanResult = nil
                scanStatus = "Card changed. Run HF Scan again."
            }
            if let deviceProfile, cardRead.result != nil { onActivity?(deviceProfile, .readCard) }
        }
        if command == .iso14443AInfo || command == .em410xReader {
            if !basicRead.complete(command: command, scan: scanResult) {
                if basicRead.result != nil {
                    scanResult = nil
                    scanStatus = "Card changed. Run Scan again."
                }
            } else if let deviceProfile {
                onActivity?(deviceProfile, .readCard)
            }
        }
        if command == .version {
            if protocolMismatchDetected { return }
            let continuingConnection = deviceProfile != nil
            guard let endpoint = activeEndpoint else { return }
            let candidates = (activeRoute.map { [$0] } ?? ConnectionClientRoute.allCases).compactMap { route in
                DeviceProfileParser.parse(deviceOutput, endpoint: endpoint, expectedFamily: route.expectedFamily)
                    .map { (route, $0) }
            }
            guard candidates.count == 1, let (route, profile) = candidates.first else {
                fail("The connected device could not be identified as a supported Reader. Check the selected device and client.")
                return
            }
            if let clientURL, let prepared = clientRegistry?.preparedClients().first(where: { $0.executable.resolvingSymlinksInPath() == clientURL.resolvingSymlinksInPath() }) {
                guard route == .proxmark5, ReaderClientRegistry.matches(profile, client: prepared) else {
                    fail("The prepared PM5 client does not match this reader. Select the correct Reader and matching Client.")
                    return
                }
                pm5ClientURL = clientURL
            }
            activeRoute = route
            selectedRoute = route
            selectedConnection = endpoint.transport
            if endpoint.transport == .ble || endpoint.transport == .wifi {
                guard profile.hardware.isProxmark5, let uid = profile.hardware.uniqueIdentifier,
                      expectedWirelessUID == nil || expectedWirelessUID == uid else {
                    fail("Wireless identity does not match the expected Proxmark5.")
                    return
                }
            }
            expectedWirelessUID = nil
            if route == .proxmark5, let clientURL, let clientRegistry {
                try? clientRegistry.record(profile: profile, serial: endpoint.transport == .usb ? usbSerial(address: endpoint.address) : nil, executable: clientURL)
            }
            if operationReconnecting, let previous = deviceProfile {
                guard previous.hardware.uniqueIdentifier == profile.hardware.uniqueIdentifier,
                      previous.hardware.family == profile.hardware.family else {
                    fail("A different reader appeared while reconnecting after Stop.")
                    return
                }
            }
            deviceProfile = profile
            status = .connected
            if endpoint.transport == .wifi { rememberWiFiHost() }
            if operationReconnecting {
                operationReconnecting = false
                operationRestartTask = nil
                scanStatus = "Stopped"
            }
            if !continuingConnection { onActivity?(profile, .connected) }
        }
        activeCommand = nil
        terminalCommandActive = false
        connectionTimeout?.cancel()
        if command == .version && !firmwareOperationActive { usbCharging.connected() }
        if comparisonCommand == command {
            let continuation = comparisonContinuation
            comparisonContinuation = nil
            comparisonCommand = nil
            continuation?.resume()
        }
    }

    var activeUSBPresent: Bool {
        guard let activeEndpoint, activeEndpoint.transport == .usb else { return false }
        return transport.availableEndpoints().contains { $0.transport == .usb &&
            SerialPorts.deviceIdentifier(for: $0.address) == SerialPorts.deviceIdentifier(for: activeEndpoint.address) }
    }

    func disconnectIntentionally() async {
        if intentionalDisconnecting {
            while intentionalDisconnecting { try? await Task.sleep(for: .milliseconds(20)) }
            return
        }
        intentionalDisconnecting = true
        let warning = await usbCharging.prepareToDisconnect()
        disconnect()
        intentionalDisconnecting = false
        if let warning { errorMessage = warning }
    }

    func disconnect() {
        operationRestartTask?.cancel()
        operationRestartTask = nil
        operationReconnecting = false
        operationCancellationRequested = false
        activeT5577Risk = nil
        compatibilityRetry?.cancel()
        compatibilityRetry = nil
        terminalReviewTask?.cancel()
        terminalReviewedCommands = []
        reviewedExecutableHash = nil
        drainOutputTail()
        finishTerminal()
        usbCharging.disconnected()
        if bwmActive { _ = parser.finish() }
        bwm.invalidateTelemetry()
        wirelessTask?.cancel()
        wirelessPreparing = false
        bluetooth.stopSearch()
        bluetooth.disconnect()
        wirelessBridge.stop()
        wirelessEndpoint = nil
        bwmTimeout?.cancel()
        let pendingBWM = bwmContinuation
        bwmContinuation = nil
        bwmActive = false
        bwmCommand = nil
        managedBWM = false
        bwmOutput = ""
        pendingBWM?.resume(throwing: BWMError.unavailable("PM5 disconnected; verify the resulting BWM state after reconnecting."))
        connectionTimeout?.cancel()
        drainOutputTail()
        let pendingComparison = comparisonContinuation
        comparisonContinuation = nil
        comparisonCommand = nil
        pendingComparison?.resume(throwing: ControlledWriteError.disconnected)
        let pendingRecovery = recoveryContinuation
        recoveryContinuation = nil
        recoveryActive = false
        recoveryCommand = nil
        recoveryIdentifier = nil
        recoveryCancelled = false
        pendingRecovery?.resume(throwing: ControlledWriteError.disconnected)
        let pendingProtectedRead = protectedReadContinuation
        protectedReadContinuation = nil
        protectedReadActive = false
        protectedReadCommand = nil
        pendingProtectedRead?.resume(throwing: ControlledWriteError.disconnected)
        let pendingDeepCapture = deepCaptureContinuation
        deepCaptureContinuation = nil
        deepCaptureActive = false
        deepCaptureExpectedCSN = nil
        deepCaptureFamily = nil
        if let directory = deepCaptureCommand?.directory { try? FileManager.default.removeItem(at: directory) }
        deepCaptureCommand = nil
        pendingDeepCapture?.resume(throwing: ControlledWriteError.disconnected)
        let pendingT5577 = t5577Continuation
        t5577Continuation = nil
        t5577Active = false
        t5577Output = ""
        pendingT5577?.resume(throwing: ControlledWriteError.disconnected)
        if activeCommand == .iclassInfo { cardRead.interrupt() }
        if activeCommand == .iso14443AInfo || activeCommand == .em410xReader { basicRead.interrupt() }
        cardRead.invalidate()
        hidRead.reset()
        if activeCommand?.category == .scan { scanStatus = "Interrupted" }
        activeCommand = nil
        emulationState = .idle
        emulationMessage = nil
        securityActive = false
        securityCommand = nil
        securityExpectedCSN = nil
        attemptedAutomaticDevices.formUnion(endpoints.filter { $0.transport == .usb }
            .map { SerialPorts.deviceIdentifier(for: $0.address) })
        selectedRoute = nil
        selectedTransport = .usb
        selectedConnection = nil
        activeEndpoint = nil
        activeRoute = nil
        transport.disconnect()
        status = .disconnected
        if !operationReconnecting { deviceProfile = nil }
        deviceOutput = ""
    }

    func clearOutput() {
        terminalPaneOutput = ""
        terminalPaneEvents = []
        output = ""
        outputEvents = []
    }

    func restoreTerminalOutput(_ completedOutput: String?) {
        terminalPaneOutput = completedOutput ?? ""
        terminalPaneEvents = terminalPaneOutput.isEmpty ? [] : [TerminalOutputEvent(date: Date(), text: terminalPaneOutput)]
    }

    func displayedTerminalOutput(showTimestamps: Bool) -> String {
        guard showTimestamps else { return terminalPaneOutput }
        return terminalPaneEvents.map { event in
            let stamp = event.date.formatted(date: .omitted, time: .standard)
            return event.text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.isEmpty ? "" : "[\(stamp)] \($0)" }.joined(separator: "\n")
        }.joined()
    }
    func clearScanOutput() {
        guard activeCommand == nil else { return }
        cardRead.reset()
        basicRead.reset()
        hidRead.reset()
        securityResult = nil
        securityOutput = ""
        scanOutput = ""
        scanResult = nil
        scanStatus = "Ready"
    }

    private func startResponseTimeout() {
        connectionTimeout?.cancel()
        let timeout: Duration = activeCommand != .version || securityActive || recoveryActive || protectedReadActive || deepCaptureActive || t5577Active ? .seconds(180) : .seconds(12)
        connectionTimeout = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, activeCommand != nil || securityActive || recoveryActive || protectedReadActive || deepCaptureActive || t5577Active else { return }
            fail("Command timed out. Check the device connection.")
        }
    }

    private func receive(_ data: Data) {
        guard isActive else { return }
        for line in parser.append(data) {
            if bwmActive {
                let safe = bwmCommand?.isSensitive == true ? BWMOutputParser.safeProvisioningLine(line) : BWMOutputParser.redacted(line)
                bwmOutput += safe + "\n"
                bwm.observeOperationOutput(safe)
                if !managedBWM && !safe.isEmpty { appendOutput(safe + "\n") }
                continue
            }
            let visibleLine = redactedProtectedReadOutput(line)
            if outputSensitivity == .ordinary { appendOutput(visibleLine + "\n") }
            if terminalCommandActive { lastTerminalOutput += line + "\n" }
            if activeCommand == .iclassInfo { cardRead.append(line + "\n") }
            if activeCommand == .iso14443AInfo || activeCommand == .em410xReader { basicRead.append(line + "\n") }
            if activeCommand == .version { deviceOutput += line + "\n" }
            if activeCommand == .version && status == .connecting &&
                line.contains("Capabilities structure version sent by Proxmark3 is not the one expected by this client!") {
                protocolMismatchDetected = true
            }
            if securityActive { securityOutput += line + "\n" }
            if recoveryActive { recoveryOutput += line + "\n" }
            if protectedReadActive { protectedReadOutput += visibleLine + "\n" }
            if deepCaptureActive { deepCaptureOutput += line + "\n" }
            if t5577Active { t5577Output += line + "\n" }
            if activeCommand?.category == .scan {
                scanOutput += line + "\n"
            }
        }
    }

    private func beginOutput(_ sensitivity: CommandOutputSensitivity) {
        drainOutputTail()
        outputSensitivity = sensitivity
    }

    private func drainOutputTail() {
        let tail = parser.finish()
        guard !tail.isEmpty else { return }
        if bwmActive { return }
        if outputSensitivity == .secret {
            if securityActive { securityOutput += tail }
            if recoveryActive { recoveryOutput += tail }
            if protectedReadActive { protectedReadOutput += redactedProtectedReadOutput(tail) }
        } else {
            appendOutput(tail)
            if terminalCommandActive { lastTerminalOutput += tail }
        }
    }

    private func redactedProtectedReadOutput(_ text: String) -> String {
        guard let command = protectedReadCommand else { return text }
        return command.displayedKeyVariants.reduce(text) { output, key in
            output.replacingOccurrences(of: key, with: "[hidden key]", options: .caseInsensitive)
        }
    }

    private func appendOutput(_ text: String) {
        if terminalCommandActive {
            terminalPaneOutput = String((terminalPaneOutput + text).suffix(200_000))
            terminalPaneEvents.append(TerminalOutputEvent(date: Date(), text: text))
            while terminalPaneEvents.count > 1 && terminalPaneEvents.reduce(0, { $0 + $1.text.count }) > 200_000 {
                terminalPaneEvents.removeFirst()
            }
        }
        output += text
        outputEvents.append(TerminalOutputEvent(date: Date(), text: text))
        if output.count > 250_000 {
            output = String(output.suffix(200_000))
            while outputEvents.count > 1 && outputEvents.reduce(0, { $0 + $1.text.count }) > 200_000 {
                outputEvents.removeFirst()
            }
        }
    }


    var manualWiFiEndpoint: ConnectionEndpoint? {
        let host = wifiAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConnectionEndpoint.validNetworkHost(host) else { return nil }
        return ConnectionEndpoint(transport: .wifi, address: "\(host):\(Self.bwmWiFiPort)")
    }

    func selectRecentWiFiHost(_ host: String) {
        guard recentWiFiHosts.contains(host) else { return }
        wifiAddress = host
    }

    private func rememberWiFiHost() {
        let host = wifiAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConnectionEndpoint.validNetworkHost(host) else { return }
        recentWiFiHosts.removeAll { $0.caseInsensitiveCompare(host) == .orderedSame }
        recentWiFiHosts.insert(host, at: 0)
        recentWiFiHosts = Array(recentWiFiHosts.prefix(5))
        transportPreferences?.set(recentWiFiHosts, forKey: "recentBWMWiFiHosts")
    }

    var runtimeClientURL: URL? { clientURL }

    private func usbSerial(address: String) -> String? {
        MacFirmwareUSBDiscovery().devices().first { $0.contains(address) }?.serialNumber
    }

    private func retryCompatibleClient() -> Bool {
        guard !firmwareOperationActive, status == .connecting, let endpoint = activeEndpoint,
              activeRoute == nil || activeRoute == .proxmark5,
              let version = BWMOutputParser.capture(#"\(v(\d+) != v\d+\)"#, output),
              let required = Int(version),
              let client = clientRegistry?.preparedClients().first(where: {
                  $0.manifest.capabilitiesVersion == required && !attemptedClients.contains($0.executable.path)
              }) else { return false }
        let raw = output
        let attempted = attemptedAutomaticDevices
        let clients = attemptedClients
        let route = activeRoute
        disconnect()
        attemptedAutomaticDevices = attempted
        attemptedClients = clients
        status = .connecting
        compatibilityRetry = Task { [weak self] in
            guard let self else { return }
            do {
                try await transport.waitUntilDisconnected()
                try Task.checkCancellation()
                status = .disconnected
                pm5ClientURL = client.executable
                if endpoint.transport == .usb {
                    connectUsing(client.executable, address: endpoint.address, route: route)
                } else {
                    selectedConnection = endpoint.transport
                    selectedRoute = .proxmark5
                    connectWireless(executable: client.executable)
                }
                output = raw + "\nRetrying identification with verified matching-capabilities client.\n" + output
            } catch {
                if !Task.isCancelled { fail("The matching client could not reconnect. Prepare the Client in Device → Firmware.") }
            }
        }
        return true
    }

    private func connectWireless(executable: URL?) {
        guard !isActive, !wirelessPreparing else { return }
        wirelessPreparing = true
        errorMessage = nil
        wirelessTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await transport.waitUntilDisconnected()
                let endpoint: ConnectionEndpoint
                if selectedTransport == .ble, let id = selectedPeripheral {
                    expectedWirelessUID = nil
                    try await bluetooth.connect(id)
                    let port = try await wirelessBridge.start()
                    endpoint = ConnectionEndpoint(transport: .ble, address: id.uuidString,
                                                  clientAddress: "tcp:127.0.0.1:\(port)")
                } else if selectedTransport == .wifi, let manual = manualWiFiEndpoint {
                    expectedWirelessUID = bwm.wifiUID
                    endpoint = manual
                } else { throw BWMError.unavailable("Discover the PM5 or obtain its Wi-Fi address first.") }
                try Task.checkCancellation()
                wirelessEndpoint = endpoint
                wirelessPreparing = false
                connectUsing(executable, address: endpoint.address, route: .proxmark5)
            } catch {
                wirelessPreparing = false
                if !(error is CancellationError) { fail(error.localizedDescription) }
            }
        }
    }

    func switchToWiFi() {
        guard canExecute, deviceProfile?.hardware.isProxmark5 == true,
              let uid = deviceProfile?.hardware.uniqueIdentifier, bwm.wifi.state == .connected, bwm.wifiUID == uid else { return }
        Task {
            await disconnectIntentionally()
            expectedWirelessUID = uid
            selectedTransport = .wifi
            wifiAddress = bwm.wifi.ip ?? ""
            selectedRoute = .proxmark5
            connect()
        }
    }

    func executeManagedCharging(_ command: BWMCommand, timeout: Duration) async throws -> String {
        switch command {
        case .status, .charging: break
        default: throw BWMError.unavailable("Unsupported charging request.")
        }
        guard USBChargingController.eligible(profile: deviceProfile, endpoint: activeEndpoint), activeUSBPresent else {
            throw BWMError.unavailable("Direct USB PM5 session is unavailable.")
        }
        if case .charging = command {
            guard bwm.isCurrent, bwm.chargerVerified else {
                throw BWMError.unavailable("Charging control has not been verified.")
            }
        }
        return try await executeBWM(command, managed: true, timeout: timeout)
    }

    func executeBWM(_ command: BWMCommand, managed: Bool = false, timeout: Duration? = nil) async throws -> String {
        guard (managed ? idleSession : canExecute), deviceProfile?.hardware.isProxmark5 == true,
              !command.requiresHost || (bwm.isCurrent && bwm.status.hostSupport == .confirmed) else {
            throw BWMError.unavailable("Connect an identified PM5 and refresh Battery / Wireless status first.")
        }
        if command.isUpgrade && !bwm.permitsPreparedUpload { throw BWMError.unavailable("Prepare and confirm the BWM update first.") }
        _ = try command.input()
        bwmActive = true
        managedBWM = managed
        bwmCommand = command
        bwmOutput = ""
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                bwmContinuation = continuation
                do { try transport.sendBWM(command) }
                catch { finishBWM(error: error); return }
                bwmTimeout = Task { [weak self] in
                    try? await Task.sleep(for: timeout ?? (command.isUpgrade ? .seconds(600) : .seconds(45)))
                    guard !Task.isCancelled, let self, bwmActive else { return }
                    if managed {
                        let pending = bwmContinuation
                        bwmContinuation = nil
                        pending?.resume(throwing: BWMError.unavailable("Charging control timed out; waiting for the client to finish."))
                    } else {
                        fail("BWM response timed out. Reconnect and verify its state.")
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, !command.isUpgrade else { return }
                disconnect()
            }
        }
    }

    private func finishBWM(error: Error? = nil) {
        let pending = bwmContinuation
        let output = bwmOutput
        bwmContinuation = nil
        bwmActive = false
        bwmCommand = nil
        managedBWM = false
        bwmOutput = ""
        bwmTimeout?.cancel()
        if let error { pending?.resume(throwing: error) }
        else { pending?.resume(returning: output) }
    }

    private func fail(_ message: String) {
        let safeMessage = outputSensitivity == .secret ? outputSensitivity.failureMessage :
            ((activeEndpoint?.transport == .wifi || selectedTransport == .wifi) ? WiFiConnectionFailure.message(for: message, evidence: output) : message)
        if terminalCommandActive {
            drainOutputTail()
            if !lastTerminalOutput.isEmpty && !lastTerminalOutput.hasSuffix("\n") { lastTerminalOutput += "\n" }
            lastTerminalOutput += safeMessage + "\n"
            appendOutput(safeMessage + "\n")
        }
        if status == .connecting || deviceProfile == nil {
            connectionFailure = ConnectionFailureEvidence(message: safeMessage, executable: clientURL?.path,
                executableHash: clientURL.flatMap { PackagedClientIdentity.hash(of: $0) },
                endpoint: activeEndpoint?.address, rawOutput: BWMOutputParser.redacted(output))
        }
        let attempted = attemptedAutomaticDevices
        disconnect()
        attemptedAutomaticDevices = attempted
        errorMessage = safeMessage
        status = .failed
    }
}
