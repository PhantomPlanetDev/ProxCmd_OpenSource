import Foundation

nonisolated enum BWMUpdatePhase: String {
    case idle = "Not prepared"
    case preparing = "Preparing"
    case validating = "Validating"
    case ready = "Prepared · awaiting confirmation"
    case uploading = "Uploading"
    case rebooting = "Rebooting Wireless Module"
    case reconnecting = "Reconnect PM5 to verify"
    case verifying = "Verifying installed BWM firmware"
    case success = "Installed and verified"
    case failure = "Verification needed"
    case cancelled = "Cancelled"
}

nonisolated struct BWMUpdateState {
    private(set) var phase = BWMUpdatePhase.idle
    private(set) var progress: Int?
    private(set) var uploadBytes: Int?
    private(set) var uploadSize: Int?
    private(set) var uploadAcknowledged = false
    private(set) var expectedUID: String?
    private(set) var expectedHash: String?

    static func gate(pm5: Bool, uid: String?, status: BWMStatus, idle: Bool, validImage: Bool) -> String? {
        if !pm5 || uid == nil { return "Connect a Proxmark5 and refresh its device information." }
        if !idle { return "Finish the active operation first." }
        if status.hostSupport != .confirmed { return "Main Firmware support for BWM is not verified. Refresh status or prepare BWM-capable Main Firmware." }
        if !status.responsive {
            return status.moduleDescription == "Not responding" ?
                "The wireless module did not respond. Check power and PM5 host compatibility before updating." :
                "The wireless module version could not be determined. Refresh status and check PM5 host compatibility before updating."
        }
        guard let percent = status.chargePercent else { return "Battery charge cannot be verified." }
        if percent < 50 { return "Charge the battery to at least 50% before updating BWM." }
        if !validImage { return "Prepare and verify the official BWM application image first." }
        return nil
    }

    mutating func beginPreparation() { phase = .preparing; progress = nil; uploadBytes = nil; uploadSize = nil; uploadAcknowledged = false }
    mutating func validating() { phase = .validating }
    mutating func prepare(uid: String, hash: String) {
        phase = .ready; expectedUID = uid; expectedHash = hash; uploadAcknowledged = false; progress = nil
    }
    mutating func begin(uid: String, hash: String) throws {
        guard (phase == .ready || phase == .validating), uid == expectedUID, hash == expectedHash else {
            throw BWMError.unavailable("The PM5 or BWM download changed. Prepare the update again.")
        }
        phase = .uploading
        progress = nil
        uploadBytes = nil
        uploadSize = nil
    }
    mutating func observe(_ line: String) {
        guard phase == .uploading || phase == .rebooting else { return }
        for value in BWMOutputParser.lines(line.replacingOccurrences(of: #"\x1b\[[0-9;]*[A-Za-z]|[\x00-\x1f]"#, with: "", options: .regularExpression)) {
            if value.contains("restarting OTA from the beginning") {
                progress = nil; uploadBytes = nil; uploadSize = nil
            }
            if phase == .uploading,
               let total = BWMOutputParser.capture(#"^Uploading ([0-9]+) bytes of ESP firmware over the BWM link\.\.\.$"#, value).flatMap(Int.init),
               total > 0, total <= BWMFirmwareImage.maximumSize {
                uploadSize = total
                uploadBytes = 0
                progress = 0
            }
            if phase == .uploading, let total = uploadSize,
               let sent = BWMOutputParser.capture(#"\[\s*([0-9]+) mV /\s*[0-9]+ V /\s*[0-9]+ Vmax \]$"#, value).flatMap(Int.init),
               sent >= (uploadBytes ?? 0), sent <= total {
                uploadBytes = sent
                progress = Int(Double(sent) / Double(total) * 100)
            }
            if value == "BWM firmware uploaded; resetting the PM5 to re-sync the link..." {
                uploadAcknowledged = true; phase = .rebooting; progress = nil
            }
        }
    }
    mutating func startVerification() { phase = .verifying; progress = nil }
    mutating func awaitReconnect() { phase = uploadAcknowledged ? .reconnecting : .failure }
    mutating func verify(uid: String?, runningVersion: String?, expectedVersion: String) throws {
        phase = .verifying
        guard uploadAcknowledged, uid == expectedUID, runningVersion == expectedVersion else {
            phase = .failure
            throw BWMError.unavailable("The same PM5 and expected running BWM version could not both be verified.")
        }
        phase = .success
    }
    mutating func fail() { phase = .failure; progress = nil }
    mutating func cancel() { if phase == .ready { phase = .cancelled } }
}
