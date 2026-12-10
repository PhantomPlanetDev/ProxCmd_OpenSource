import Foundation

nonisolated enum MobileClientIdentity {
    static let revision = String(cString: pc_source_revision())
    static let buildVersion = String(cString: pc_build_version())
    static var capabilities: Int { Int(pc_capabilities_version()) }
    static var connectedReaderCapabilities: Int? {
        let version = Int(pc_runtime_capabilities())
        return version >= 0 ? version : nil
    }
    static var terminalDisplay: String { display }
    static var display: String {
        guard let version = IcemanReleaseVersion.normalize(buildVersion)?.description else {
            return "Iceman client identity unavailable"
        }
        if version == "v4.23346" { return "\(version) (Frosty Lemon) · r\(capabilities)" }
        return "\(version) (Iceman Dev Build) · r\(capabilities)"
    }
    static func readerDisplay(_ profile: DeviceProfile, capabilities: Int?) -> String {
        guard profile.hardware.isProxmark5,
              let version = IcemanReleaseVersion.normalize(profile.firmware.version)?.description else {
            return profile.publicFirmwareName
        }
        let description = RRGGitDescription.parse(profile.firmware.version)
        let isDevelopment = description?.distance != nil || description?.dirty == true
        let label = isDevelopment ? "Dev Build" : "Frosty Lemon"
        let revision = capabilities.map { " · r\($0)" } ?? ""
        return "\(version) (\(label))\(revision)"
    }
}

nonisolated final class NativeClientEngine: @unchecked Sendable {
    static let shared = NativeClientEngine()
    private let queue = DispatchQueue(label: "ProxCmd.NativeIceman")
    private let control = DispatchQueue(label: "ProxCmd.NativeIceman.Control")
    private let lock = NSLock()
    private var sink: (@Sendable (String) -> Void)?
    private var sender: (@Sendable (Data, @escaping @Sendable (Bool) -> Void) -> Void)?
    private var initialized = false
    private var execution: NativeExecution?
    private var transcript = ""
    private init() {}
    func configure(send: @escaping @Sendable (Data, @escaping @Sendable (Bool) -> Void) -> Void, output: @escaping @Sendable (String) -> Void) {
        lock.withLock { sender = send; sink = output }
    }
    func receive(_ data: Data) { data.withUnsafeBytes { bytes in pc_receive(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) } }
    func transportReady(_ ready: Bool) { pc_transport_state(ready ? 1 : 0) }
    func cancel() { lock.withLock { execution?.cancelled = true; pc_cancel() }; control.async { pc_request_stop() } }
    func connect() async -> Int32 { await perform { pc_connect() } }
    func disconnect() async { _ = await perform { pc_disconnect(); return 0 } }
    func execute(_ command: String) async -> NativeCommandResult {
        let request = NativeExecution()
        lock.withLock { execution = request }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                initialize()
                control.sync {}
                let permitted = lock.withLock { transcript = ""; if request.cancelled { return false }; pc_prepare_execute(); return true }
                let status = permitted ? command.withCString { pc_execute($0) } : -5
                let result = lock.withLock { NativeCommandResult(status: status, output: transcript, cancelled: request.cancelled || pc_cancelled() != 0) }
                lock.withLock { if execution === request { execution = nil } }
                continuation.resume(returning: result)
            }
        }
    }
    private func perform(_ body: @escaping @Sendable () -> Int32) async -> Int32 {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                initialize()
                continuation.resume(returning: body())
            }
        }
    }
    private func initialize() {
                if !initialized {
                    pc_initialize({ bytes, length, _ in
                        guard let bytes else { return -1 }
                        return NativeClientEngine.shared.send(Data(bytes: bytes, count: length))
                    }, { text, _ in
                        guard let text else { return }
                        NativeClientEngine.shared.emit(String(cString: text))
                    }, nil)
                    let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || ProcessInfo.processInfo.arguments.contains("--mobile-ui-testing")
                    let root = FileManager.default.urls(for: testing ? .cachesDirectory : .documentDirectory, in: .userDomainMask)[0].appending(path: testing ? "ClientQA/" + UUID().uuidString : "Client Files")
                    do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); root.path.withCString { pc_storage_path($0) } }
                    catch { emit("Client file storage is unavailable: " + error.localizedDescription + "\n") }
                    initialized = true
                }
    }
    private func emit(_ text: String) { let target = lock.withLock { transcript += text; return sink }; target?(text) }
    private func send(_ data: Data) -> Int32 {
        guard let target = lock.withLock({ sender }) else { return -1 }
        let result = NativeSendResult()
        target(data) { success in result.complete(success) }
        guard result.signal.wait(timeout: .now() + 5) == .success else { return -1 }
        return result.success ? 0 : -1
    }
}

nonisolated private final class NativeSendResult: @unchecked Sendable {
    let signal = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value = false
    var success: Bool { lock.withLock { value } }
    func complete(_ success: Bool) { lock.withLock { value = success }; signal.signal() }
}

nonisolated enum MobileCommandGate {
    static func validate(_ command: String, readOnly: Bool) throws -> String {
        if readOnly && ["hw bwm wifi status", "hw bwm charge on", "hw bwm charge off"].contains(command) { return command }
        let validated = try TerminalCommandPolicy.validate(command, readOnly: readOnly, reviewedCommands: MobileClientContract.reviewedCommands)
        let tokens = TerminalCommandPolicy.tokenize(validated) ?? []
        let path = tokens.map { $0.lowercased() }.joined(separator: " ")
        if path.hasPrefix("hw bootloader") || path.hasPrefix("hw reset") || path.hasPrefix("hw connect") || tokens.first?.lowercased() == "script" || tokens.first?.lowercased() == "mqtt" || path.contains(" relay") {
            throw BWMError.unavailable("This command is unavailable in the mobile session.")
        }
        return validated
    }
}

nonisolated enum MobileTerminalInput {
    static func prepare(_ input: String) throws -> String {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { throw BWMError.unavailable("Enter a command.") }
        return command
    }
}

nonisolated struct NativeCommandResult: Sendable { let status: Int32; let output: String; var cancelled: Bool = false }

nonisolated private final class NativeExecution: @unchecked Sendable { var cancelled = false }
