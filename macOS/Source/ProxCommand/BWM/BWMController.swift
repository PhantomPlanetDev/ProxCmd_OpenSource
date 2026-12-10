import Foundation
import Observation

@MainActor
@Observable
final class BWMController {
    weak var connection: ConnectionModel?
    private(set) var status = BWMStatus()
    private(set) var wifi = BWMWiFiStatus()
    private(set) var bleFields: [String: String] = [:]
    private(set) var diagnostics = ""
    private(set) var message: String?
    private(set) var working = false
    private(set) var downloading = false
    private(set) var preparationStatus = "Not prepared"
    private(set) var buildToolsReady = false
    private(set) var package: BWMFirmwarePackage?
    private(set) var update = BWMUpdateState()
    private(set) var permitsPreparedUpload = false
    private var telemetryUID: String?
    private(set) var chargerVerified = false
    private(set) var wifiUID: String?
    private let store: BWMFirmwareStore

    init(store: BWMFirmwareStore? = nil) {
        let store = store ?? .applicationSupport
        self.store = store
        package = store.load()
        if package != nil { preparationStatus = "Prepared" }
    }

    var isCurrent: Bool { telemetryUID != nil && telemetryUID == connection?.deviceProfile?.hardware.uniqueIdentifier && connection?.status == .connected }
    var canControl: Bool { isCurrent && status.hostSupport == .confirmed && status.responsive && connection?.canExecute == true && !working }
    var reserved: Bool { working || downloading || [.ready, .uploading, .rebooting, .reconnecting, .verifying].contains(update.phase) }
    var batteryPercent: Int? { isCurrent ? status.chargePercent : nil }
    var supportsBLESettings: Bool { bleFields["Pairing"] != nil }
    var supportsBLEEnable: Bool { bleFields["BLE"].map { !$0.contains("without the on/off switch") } == true }
    var installReason: String? {
        BWMUpdateState.gate(pm5: connection?.deviceProfile?.hardware.isProxmark5 == true,
            uid: connection?.deviceProfile?.hardware.uniqueIdentifier, status: isCurrent ? status : BWMStatus(),
            idle: connection?.canExecute == true && !working, validImage: package != nil)
    }

    func refresh() async {
        guard !working else { return }
        working = true; message = nil
        defer { working = false }
        do { try await refreshStatus() }
        catch { message = error.localizedDescription }
    }

    private func refreshStatus() async throws {
        guard let connection else { throw BWMError.unavailable("Connect a PM5 first.") }
        let raw = try await connection.executeBWM(.status)
        acceptStatus(raw)
    }

    func acceptStatus(_ raw: String) {
        status = BWMOutputParser.status(raw)
        chargerVerified = status.supportsCharging
        telemetryUID = connection?.deviceProfile?.hardware.uniqueIdentifier
        diagnostics = raw
    }

    func invalidateChargingState() {
        status.fields.removeValue(forKey: "Charge enable")
        status.fields.removeValue(forKey: "Charge status")
    }

    private func verifyIdentity() async throws {
        guard let connection, let endpoint = connection.activeEndpoint,
              let expected = connection.deviceProfile?.hardware.uniqueIdentifier else {
            throw BWMError.unavailable("PM5 identity is unavailable.")
        }
        let raw = try await connection.executeBWM(.identity)
        guard let profile = DeviceProfileParser.parse(raw, endpoint: endpoint, expectedFamily: .proxmark5),
              profile.hardware.isProxmark5, profile.hardware.uniqueIdentifier == expected else {
            connection.disconnect()
            throw BWMError.unavailable("PM5 identity changed before the BWM operation.")
        }
    }

    func run(_ command: BWMCommand) async {
        guard canControl else { return }
        working = true; message = nil
        defer { working = false }
        do {
            guard let connection else { return }
            let raw = try await connection.executeBWM(command)
            diagnostics = raw
            switch command {
            case .wifiStatus, .wifiStop:
                wifi = BWMOutputParser.wifi(raw, port: wifi.port)
                wifiUID = connection.deviceProfile?.hardware.uniqueIdentifier
                if case .wifiStop = command, connection.activeEndpoint?.transport == .wifi { connection.disconnect() }
            case .bleStatus:
                bleFields = [:]
                for line in BWMOutputParser.lines(raw) {
                    for name in ["BLE", "Name", "Address", "Pairing", "Bonded devices", "TX power"] {
                        if let value = BWMOutputParser.capture("^" + name + #"\.{2,}\s+(.+)$"#, line) { bleFields[name] = value }
                    }
                }
                if bleFields.isEmpty { message = "BLE settings are unavailable in this client or BWM firmware." }
            default:
                message = command.restartsConnection ? "Reconnect and refresh status to verify the change." : "Refresh status to verify the change."
            }
        } catch { message = error.localizedDescription }
    }

    func join(_ config: BWMWiFiConfiguration) async {
        guard canControl, let connection else { return }
        working = true; message = nil
        defer { working = false }
        do {
            _ = try config.command()
            let raw = try await connection.executeBWM(.join(config))
            wifi = BWMOutputParser.wifi(raw, port: config.port)
            wifiUID = connection.deviceProfile?.hardware.uniqueIdentifier
            diagnostics = config.password.isEmpty ? raw : raw.replacingOccurrences(of: config.password, with: "[hidden]")
            if wifi.state != .connected {
                let check = try await connection.executeBWM(.wifiStatus)
                wifi = BWMOutputParser.wifi(check, port: config.port)
                diagnostics += config.password.isEmpty ? check : check.replacingOccurrences(of: config.password, with: "[hidden]")
            }
            if wifi.state != .connected { message = "Wi-Fi is not ready. Check the network, then refresh Wi-Fi status." }
        } catch {
            let detail = error.localizedDescription
            message = config.password.isEmpty ? detail : detail.replacingOccurrences(of: config.password, with: "[hidden]")
        }
    }

    func checkBuildTools() async {
        guard !downloading else { return }
        buildToolsReady = await Task.detached { (try? BWMBuildTools.applicationCache.detect()) != nil }.value
    }

    func downloadBuildTools() async {
        guard !reserved else { return }
        downloading = true; message = nil
        preparationStatus = "Preparing ESP-IDF v" + BWMBuildTools.version + " for ESP32-C2"
        defer { downloading = false }
        do {
            _ = try await Task.detached { try BWMBuildTools.applicationCache.acquire() }.value
            buildToolsReady = true
            preparationStatus = "Build tools ready"
        } catch { preparationStatus = "Failed"; message = error.localizedDescription }
    }

    func prepareFirmware() async {
        guard !reserved else { return }
        downloading = true; message = nil
        update = BWMUpdateState()
        defer { downloading = false }
        do {
            let (data, provenance) = try await BWMArtifactAcquisition().prepare { [weak self] stage in
                await self?.reportPreparation(stage)
            }
            package = try store.save(data, provenance: provenance)
            preparationStatus = "Prepared"
        } catch { preparationStatus = "Failed"; message = error.localizedDescription }
    }

    private func reportPreparation(_ stage: String) { preparationStatus = stage }

    func deleteDownload() {
        guard let package else { return }
        do { try store.delete(package, reserved: reserved); self.package = nil; preparationStatus = "Not prepared" }
        catch { message = error.localizedDescription }
    }

    func prepareUpdate() async {
        guard !reserved, let package, let connection else { return }
        working = true; message = nil
        update.beginPreparation()
        defer { working = false }
        do {
            update.validating()
            try package.verify()
            try await verifyIdentity()
            try await refreshStatus()
            if let reason = BWMUpdateState.gate(pm5: connection.deviceProfile?.hardware.isProxmark5 == true,
                uid: connection.deviceProfile?.hardware.uniqueIdentifier, status: status,
                idle: connection.canExecute, validImage: true) { throw BWMError.unavailable(reason) }
            guard let uid = connection.deviceProfile?.hardware.uniqueIdentifier else { return }
            update.prepare(uid: uid, hash: package.provenance.image.sha256)
        } catch { update.fail(); message = error.localizedDescription }
    }

    func confirmUpdate() async {
        guard update.phase == .ready, !working, let package, let connection else { return }
        working = true; message = nil
        defer { working = false; permitsPreparedUpload = false }
        update.validating()
        do {
            try package.verify()
            try await verifyIdentity()
            try await refreshStatus()
            if let reason = BWMUpdateState.gate(pm5: connection.deviceProfile?.hardware.isProxmark5 == true,
                uid: connection.deviceProfile?.hardware.uniqueIdentifier, status: status,
                idle: connection.canExecute, validImage: true) { throw BWMError.unavailable(reason) }
            try package.verify()
            try update.begin(uid: connection.deviceProfile?.hardware.uniqueIdentifier ?? "", hash: package.provenance.image.sha256)
            permitsPreparedUpload = true
            _ = try await connection.executeBWM(.upgrade(package.imageURL))
            permitsPreparedUpload = false
            update.awaitReconnect()
            if connection.isActive { connection.disconnect() }
            message = "Reconnect this PM5, then verify its BWM version."
        } catch {
            if update.uploadAcknowledged {
                update.awaitReconnect()
                message = "Upload acknowledged. Reconnect this PM5 and verify its BWM version."
            } else { update.fail(); message = error.localizedDescription }
        }
    }

    func verifyUpdate() async {
        guard update.phase == .reconnecting || update.phase == .failure, !working,
              let package, let connection, connection.canExecute else { return }
        working = true; message = nil
        update.startVerification()
        defer { working = false }
        do {
            try package.verify()
            try await verifyIdentity()
            try await refreshStatus()
            try update.verify(uid: connection.deviceProfile?.hardware.uniqueIdentifier,
                              runningVersion: status.firmware, expectedVersion: package.provenance.image.version)
            message = nil
        } catch { update.fail(); message = error.localizedDescription }
    }

    func invalidateTelemetry() { telemetryUID = nil; chargerVerified = false; bleFields = [:] }
    func cancelUpdate() { update.cancel() }
    func observeOperationOutput(_ line: String) { update.observe(line) }
}
