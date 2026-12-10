import Foundation

enum FirmwareUpdatePhase: String, CaseIterable {
    case idle = "Idle"
    case preparing = "Preparing Firmware"
    case preparationFailed = "Preparation Failed"
    case ready = "Ready"
    case awaitingBootloader = "Enter Bootloader"
    case verifyingBootloader = "Checking Connection"
    case bootloaderReady = "Bootloader Ready"
    case awaitingConfirmation = "Ready to Flash"
    case installing = "Flashing Firmware"
    case waitingForReconnect = "Waiting for Reconnect"
    case verifying = "Verifying Firmware"
    case complete = "Complete"
    case failed = "Failed"
    case cancelled = "Cancelled"
}

enum FirmwareUpdateFailure: String, Equatable {
    case preparationFailed
    case clientVerificationFailed
    case fullimageVerificationFailed
    case unsupportedDevice
    case unsupportedTransport
    case deviceDisconnected
    case ambiguousDevice
    case wrongDevice
    case bootloaderNotDetected
    case bootloaderTimeout
    case bootloaderVerificationFailed
    case bootloaderProbeFailed
    case bootloaderResponseMalformed
    case flashFailed
    case repairRequired
    case bootloaderChangeRequired
    case reconnectTimeout
    case clientConnectionFailed
    case firmwareMismatch
    case clientVersionMismatch

    var userMessage: String {
        switch self {
        case .preparationFailed: "Firmware package verification failed."
        case .clientVerificationFailed: "The matching Iceman client could not be verified."
        case .fullimageVerificationFailed: "The PM5 Main Firmware could not be verified."
        case .bootloaderNotDetected: "The connected PM5 is not responding as a bootloader."
        case .bootloaderProbeFailed: "The bootloader check could not execute. Check that the USB port is available."
        case .bootloaderResponseMalformed: "The PM5 returned an invalid bootloader response."
        case .bootloaderTimeout, .bootloaderVerificationFailed:
            "The Proxmark5 bootloader could not be verified. Check the USB data connection."
        case .deviceDisconnected: "The expected PM5 USB device disappeared."
        case .wrongDevice: "A different USB device was found instead of the expected PM5."
        case .ambiguousDevice: "More than one matching PM5 USB device was found."
        case .unsupportedDevice, .unsupportedTransport:
            "The expected Proxmark5 connection could not be verified."
        case .flashFailed: "Firmware flash could not complete. Check the USB connection before trying again."
        case .repairRequired, .bootloaderChangeRequired:
            "This firmware requires a separate bootloader procedure and cannot use the normal Flash workflow."
        case .reconnectTimeout, .clientConnectionFailed:
            "Firmware verification could not reconnect to the Proxmark5."
        case .firmwareMismatch, .clientVersionMismatch:
            "The installed firmware could not be positively verified."
        }
    }
}

enum FirmwareWorkflowError: LocalizedError, Equatable {
    case invalidTransition
    case gateNotSatisfied
    case bootloaderVerificationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidTransition: "Firmware flash could not continue from the current step."
        case .gateNotSatisfied: "Firmware flash could not start because a safety check failed."
        case .bootloaderVerificationFailed: "The Proxmark5 bootloader could not be verified."
        }
    }

    var technicalDetail: String {
        switch self {
        case .invalidTransition: "Invalid firmware workflow transition"
        case .gateNotSatisfied: "Firmware safety gate not satisfied"
        case .bootloaderVerificationFailed(let detail): detail
        }
    }
}

struct VerifiedBootloader {
    let original: FirmwareUSBDevice
    let current: FirmwareUSBDevice
    let endpoint: ConnectionEndpoint
    let diagnostic: String
}

struct FirmwareBootloaderVerifier {
    let discovery: any FirmwareUSBDiscovering
    let probe: any FirmwareBootloaderProbing

    func verify(original: FirmwareUSBDevice, client: URL) async throws -> VerifiedBootloader {
        let current = discovery.devices()
        let device: FirmwareUSBDevice
        switch FirmwareUSBMatcher.match(original: original, current: current) {
        case .matched(let matched): device = matched
        case .ambiguous:
            throw BootloaderCheckError.multipleDevices
        case .wrongDevice:
            throw BootloaderCheckError.wrongDevice
        case .disconnected:
            throw BootloaderCheckError.serialUnavailable
        }
        guard let address = device.preferredAddress else {
            throw BootloaderCheckError.serialUnavailable
        }
        let endpoint = ConnectionEndpoint(transport: .usb, address: address)
        let diagnostic = try await probe.verify(client: client, endpoint: endpoint)
        return VerifiedBootloader(original: original, current: device, endpoint: endpoint, diagnostic: diagnostic)
    }
}

struct FirmwareUpdatePlan: Equatable {
    let setIdentifier: String

    static func normal(for set: FirmwareCompatibilitySet) -> Self {
        Self(setIdentifier: set.identifier)
    }
}

enum FirmwareInstallTarget: Equatable {
    case update
    case restore(ApprovedPM5Firmware, FirmwareRestoreCatalog)
    case development(PM5DevelopmentCandidate)

    var set: FirmwareCompatibilitySet {
        switch self {
        case .update: FirmwareCatalog.local.approvedUpdate?.set ?? FirmwareCatalog.local.historicalRestoreBaseline
        case .restore(let candidate, _): candidate.set
        case .development(let candidate): candidate.set
        }
    }

    var source: FirmwareSourceIdentity {
        switch self {
        case .update: FirmwareCatalog.local.approvedUpdate?.source ?? .supported
        case .restore(let candidate, _): candidate.source
        case .development(let candidate): candidate.source
        }
    }

    var isRestore: Bool {
        if case .restore = self { return true }
        return false
    }

    func validate() throws {
        switch self {
        case .update:
            guard let approved = FirmwareCatalog.local.approvedUpdate else {
                throw FirmwareWorkflowError.gateNotSatisfied
            }
            try approved.validate()
        case .restore(let candidate, let catalog):
            guard catalog.contains(candidate) else { throw FirmwareWorkflowError.gateNotSatisfied }
            try candidate.validate()
        case .development(let candidate):
            try candidate.validate()
        }
    }
}

struct FirmwareUpdateGate {
    let target: FirmwareInstallTarget
    let activeRuntime: ActivatedFirmwareRuntime
    let profile: DeviceProfile
    let bootloader: VerifiedBootloader
    let platformIsMacOS: Bool
    let userInitiated: Bool
    let operationIsExclusive: Bool

    var set: FirmwareCompatibilitySet { target.set }

    func validate() throws {
        try target.validate()
        guard platformIsMacOS,
              operationIsExclusive,
              userInitiated,
              activeRuntime.runtime.manifest.source == target.source,
              profile.isFirmwareManagementEligible,
              profile.hardware.isProxmark5,
              profile.connection.state == .connected,
              profile.connection.transport == .usb,
              bootloader.original.contains(profile.connection.endpoint),
              bootloader.current.contains(bootloader.endpoint.address),
              bootloader.endpoint.transport == .usb,
              bootloader.original.serialNumber == bootloader.current.serialNumber,
              bootloader.original.locationID == bootloader.current.locationID,
              bootloader.original.vendorID == bootloader.current.vendorID,
              bootloader.original.productID == bootloader.current.productID,
              set.release.targetHardware == .proxmark5,
              set.requiredClientVersion == set.requiredDeviceFirmwareVersion else {
            throw FirmwareWorkflowError.gateNotSatisfied
        }
        try activeRuntime.verify(set: set)
    }
}

struct FirmwareUpdateWorkflow {
    private(set) var phase = FirmwareUpdatePhase.idle
    private(set) var failure: FirmwareUpdateFailure?
    private(set) var diagnostic = ""
    private(set) var installedFirmware: String?
    private(set) var installationStarted = false
    private(set) var transferFinished = false

    mutating func advance(to next: FirmwareUpdatePhase, gate: FirmwareUpdateGate? = nil) throws {
        let transitions: [FirmwareUpdatePhase: Set<FirmwareUpdatePhase>] = [
            .idle: [.preparing],
            .preparing: [.ready],
            .ready: [.awaitingBootloader],
            .awaitingBootloader: [.verifyingBootloader],
            .verifyingBootloader: [.bootloaderReady],
            .bootloaderReady: [.awaitingConfirmation],
            .awaitingConfirmation: [.installing],
            .installing: [.waitingForReconnect],
            .waitingForReconnect: [.verifying],
            .verifying: [.complete]
        ]
        guard transitions[phase]?.contains(next) == true else { throw FirmwareWorkflowError.invalidTransition }
        if next == .installing {
            guard let gate else { throw FirmwareWorkflowError.gateNotSatisfied }
            try gate.validate()
        }
        if next == .installing { installationStarted = true }
        if next == .waitingForReconnect { transferFinished = true }
        phase = next
    }

    mutating func verifyUpdatedDevice(_ profile: DeviceProfile, currentUSB: FirmwareUSBDevice, gate: FirmwareUpdateGate) throws {
        guard phase == .verifying else { throw FirmwareWorkflowError.invalidTransition }
        guard profile.isFirmwareManagementEligible,
              profile.hardware.isProxmark5,
              profile.hardware.uniqueIdentifier == gate.profile.hardware.uniqueIdentifier,
              profile.connection.transport == .usb,
              profile.connection.state == .connected,
              currentUSB.contains(profile.connection.endpoint),
              currentUSB.serialNumber == gate.bootloader.original.serialNumber,
              currentUSB.locationID == gate.bootloader.original.locationID,
              currentUSB.vendorID == gate.bootloader.original.vendorID,
              currentUSB.productID == gate.bootloader.original.productID else {
            fail(.wrongDevice, diagnostic: "A different device reconnected.")
            return
        }
        guard IcemanReleaseVersion.normalize(profile.firmware.clientVersion ?? "") == gate.set.requiredClientVersion else {
            fail(.clientVersionMismatch, diagnostic: "The active Iceman client does not match the prepared release.")
            return
        }
        guard IcemanReleaseVersion.normalize(profile.firmware.version) == gate.set.requiredDeviceFirmwareVersion else {
            fail(.firmwareMismatch, diagnostic: "The PM5 firmware does not match the prepared release.")
            return
        }
        installedFirmware = profile.firmware.version
        phase = .complete
    }

    mutating func resumeVerification() throws {
        guard transferFinished, phase == .failed else { throw FirmwareWorkflowError.invalidTransition }
        failure = nil
        phase = .waitingForReconnect
    }

    mutating func fail(_ reason: FirmwareUpdateFailure, diagnostic: String) {
        failure = reason
        self.diagnostic = diagnostic
        phase = phase == .preparing ? .preparationFailed : .failed
    }

    mutating func cancel() throws {
        guard ![.installing, .waitingForReconnect, .verifying, .complete].contains(phase) else {
            throw FirmwareWorkflowError.invalidTransition
        }
        phase = .cancelled
    }
}
