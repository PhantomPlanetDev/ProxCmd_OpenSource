import Foundation

@MainActor
protocol DeviceTransport: AnyObject {
    var onOutput: ((Data) -> Void)? { get set }
    var onExit: ((Int32) -> Void)? { get set }
    var onCommandCompleted: (() -> Void)? { get set }
    var onFailure: ((String) -> Void)? { get set }
    var onEmulationStarted: (() -> Void)? { get set }
    func availableEndpoints() -> [ConnectionEndpoint]
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws
    func send(_ command: DeviceCommand) throws
    func sendTerminal(_ command: String) throws
    func sendBWM(_ command: BWMCommand) throws
    func interruptTerminal() -> Bool
    func interruptOperation() -> Bool
    func startEmulation(_ command: EmulationCommand) throws
    func stopEmulation() throws
    func sendSecurity(_ command: SecurityCommand) throws
    func sendRecovery(_ command: RecoveryCommand) throws
    func sendProtectedRead(_ command: ProtectedReadCommand) throws
    func sendT5577(_ command: T5577Command) throws
    func sendCredentialWrite(_ command: CredentialWriteCommand) throws
    func disconnect()
    func waitUntilDisconnected() async throws
}

extension DeviceTransport {
    func waitUntilDisconnected() async throws { }
    var onEmulationStarted: (() -> Void)? {
        get { nil }
        set { }
    }
    func sendBWM(_ command: BWMCommand) throws { throw CocoaError(.featureUnsupported) }
    func sendTerminal(_ command: String) throws { throw CocoaError(.featureUnsupported) }
    func interruptTerminal() -> Bool { false }
    func interruptOperation() -> Bool { false }
    func startEmulation(_ command: EmulationCommand) throws { throw CocoaError(.featureUnsupported) }
    func stopEmulation() throws { throw CocoaError(.featureUnsupported) }
    func sendSecurity(_ command: SecurityCommand) throws { throw CocoaError(.featureUnsupported) }
    func sendRecovery(_ command: RecoveryCommand) throws { throw CocoaError(.featureUnsupported) }
    func sendProtectedRead(_ command: ProtectedReadCommand) throws { throw CocoaError(.featureUnsupported) }
    func sendT5577(_ command: T5577Command) throws { throw CocoaError(.featureUnsupported) }
    func sendCredentialWrite(_ command: CredentialWriteCommand) throws { throw CocoaError(.featureUnsupported) }
}
