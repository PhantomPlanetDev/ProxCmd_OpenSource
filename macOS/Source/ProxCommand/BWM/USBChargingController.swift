import Foundation
import Observation

@MainActor
@Observable
final class USBChargingController {
    weak var connection: ConnectionModel?
    private(set) var enabled: Bool
    private(set) var working = false
    private(set) var restoreNeeded = false
    private(set) var message: String?
    private(set) var diagnostics: [String] = []
    private var sessionIdentity: String?
    private var attempted = false
    private var endingSession = false
    private var restoreAttempted = false
    private var maintenance: Task<Void, Never>?
    private var deferred: Task<Void, Never>?
    var maintenanceInterval: Duration = .seconds(90)
    private var generation = UUID()
    private var operation: Task<Void, Never>?
    private let timeout: Duration

    init(enabled: Bool = false, timeout: Duration = .seconds(5)) {
        self.enabled = enabled
        self.timeout = timeout
    }

    static func eligible(profile: DeviceProfile?, endpoint: ConnectionEndpoint?) -> Bool {
        profile?.hardware.isProxmark5 == true && profile?.hardware.uniqueIdentifier != nil &&
            endpoint?.transport == .usb && profile?.connection.transport == .usb
    }

    private var eligible: Bool {
        guard let connection else { return false }
        return connection.status == .connected &&
            (sessionIdentity == nil || sessionIdentity == connection.deviceProfile?.hardware.uniqueIdentifier) &&
            Self.eligible(profile: connection.deviceProfile, endpoint: connection.activeEndpoint) &&
            connection.activeUSBPresent
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        enabled = value
        if value { attempted = false }
        restoreAttempted = false
        maintenance?.cancel(); maintenance = nil
        schedule()
    }

    func connected() {
        let identity = connection?.deviceProfile?.hardware.uniqueIdentifier
        guard identity != sessionIdentity || sessionIdentity == nil else { return }
        if sessionIdentity != nil { disconnected() }
        sessionIdentity = identity
        attempted = false
        endingSession = false
        message = nil
        schedule()
    }

    private func schedule() {
        guard !working, !endingSession, eligible else { return }
        guard enabled ? !attempted : restoreNeeded && !restoreAttempted else { return }
        guard connection?.idleSession == true else {
            if deferred == nil {
                deferred = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    deferred = nil
                    schedule()
                }
            }
            return
        }
        working = true
        operation = Task { [weak self] in
            guard let self else { return }
            let token = generation
            if enabled { await apply(token: token) }
            else { await restore(token: token) }
            guard token == generation else { return }
            working = false
            operation = nil
            schedule()
        }
    }

    private func apply(token: UUID) async {
        attempted = true
        guard let connection, eligible else { return }
        do {
            let raw = try await connection.executeManagedCharging(.status, timeout: timeout)
            guard token == generation, eligible else { return }
            connection.bwm.acceptStatus(raw)
            guard connection.bwm.status.supportsCharging else {
                message = "Charging control unavailable: charger telemetry could not be verified."
                record("USB charging pause skipped: current, voltage or charge-enable telemetry is missing or ambiguous.")
                return
            }
            guard enabled, !endingSession else { return }
            restoreNeeded = true
            restoreAttempted = false
            connection.bwm.invalidateChargingState()
            let response = try await connection.executeManagedCharging(.charging(false), timeout: timeout)
            guard token == generation, eligible else { return }
            guard Self.acknowledged(response, enabled: false) else {
                throw BWMError.unavailable("Charging pause could not be confirmed.")
            }
            let status = try await connection.executeManagedCharging(.status, timeout: timeout)
            guard token == generation, eligible else { return }
            connection.bwm.acceptStatus(status)
            guard connection.bwm.status.supportsCharging, connection.bwm.status.chargingEnabled == false else {
                throw BWMError.unavailable("Charging pause could not be confirmed.")
            }
            record("USB charging pause confirmed by telemetry.")
            maintainPause()
            message = nil
        } catch {
            guard token == generation else { return }
            connection.bwm.invalidateChargingState()
            message = "Charging pause unavailable. The reader remains connected."
            record("USB charging pause was not confirmed: " + error.localizedDescription)
        }
    }

    private func restore(token: UUID) async {
        guard restoreNeeded, eligible, let connection else { return }
        restoreAttempted = true
        connection.bwm.invalidateChargingState()
        do {
            let response = try await connection.executeManagedCharging(.charging(true), timeout: timeout)
            guard token == generation, eligible else { return }
            guard Self.acknowledged(response, enabled: true) else {
                throw BWMError.unavailable("Charging restore could not be confirmed.")
            }
            let raw = try await connection.executeManagedCharging(.status, timeout: timeout)
            guard token == generation, eligible else { return }
            connection.bwm.acceptStatus(raw)
            guard connection.bwm.status.chargingEnabled == true else {
                throw BWMError.unavailable("Charging restore could not be confirmed.")
            }
            restoreNeeded = false
            record("Normal charging restored before releasing USB.")
            message = nil
        } catch {
            guard token == generation else { return }
            connection.bwm.invalidateChargingState()
            message = "Charging restore could not be confirmed. Check the PM5 before leaving it connected."
            record("Charging restore unconfirmed: " + error.localizedDescription)
        }
    }

    func prepareToDisconnect() async -> String? {
        endingSession = true
        maintenance?.cancel(); maintenance = nil
        deferred?.cancel(); deferred = nil
        await operation?.value
        guard eligible else { return message }
        working = true
        let token = generation
        await restore(token: token)
        if token == generation { working = false }
        return message
    }

    func disconnected() {
        if restoreNeeded { record("USB session ended after a charging-pause request; charging restore was not confirmed.") }
        maintenance?.cancel(); maintenance = nil
        deferred?.cancel(); deferred = nil
        generation = UUID()
        sessionIdentity = nil
        restoreNeeded = false
        restoreAttempted = false
        working = false
        attempted = false
        endingSession = false
        operation = nil
    }

    private func maintainPause() {
        guard enabled, !endingSession, eligible else { return }
        maintenance?.cancel()
        maintenance = Task { [weak self, maintenanceInterval] in
            try? await Task.sleep(for: maintenanceInterval)
            guard !Task.isCancelled, let self, enabled, !endingSession, eligible else { return }
            maintenance = nil
            attempted = false
            schedule()
        }
    }

    private func record(_ event: String) {
        diagnostics.append(event)
        if diagnostics.count > 20 { diagnostics.removeFirst(diagnostics.count - 20) }
    }

    static func acknowledged(_ raw: String, enabled: Bool) -> Bool {
        let expected = "Charging " + (enabled ? "enabled" : "disabled") + ". Verify with hw status."
        return BWMOutputParser.lines(raw).filter { $0 == expected }.count == 1
    }
}
