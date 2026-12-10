import Foundation

enum HardwareIdentificationEvidence: String, Equatable {
    case unverified
    case verifiedHardwareVariant
}

struct DeviceHardwareIdentity: Equatable {
    enum Family: String {
        case proxmark = "Proxmark"
        case iCopyX = "iCopy-X"
        case compatible = "Compatible Proxmark Device"
    }

    let family: Family
    let model: String?
    let variant: String?
    let microcontroller: String?
    let fpga: String?
    let flash: String?
    let externalFlash: String?
    var uniqueIdentifier: String? = nil
    var identificationEvidence: HardwareIdentificationEvidence = .unverified
    var reportedFirmwareModel: String? = nil

    var displayName: String {
        if family == .iCopyX && variant == "Flash" { return "iCopy-X Flash" }
        return model ?? family.rawValue
    }
    var isProxmark5: Bool { family == .proxmark && model == "Proxmark5" }
    var hasSupportedPM3Memory: Bool {
        guard let flash else { return false }
        return flash.range(of: #"^512\s*(KB|Kb|kB)(\b|\s|$)"#, options: .regularExpression) != nil
    }
}

struct DeviceFirmwareIdentity: Equatable {
    let name: String
    let version: String
    let branch: String
    let revision: String?
    let buildDate: String?
    let bootromVersion: String?
    let osVersion: String
    let compiler: String?
    let clientVersion: String?
    var rawBuildString: String? = nil

    var displayName: String { name + " " + version }

    var publicDisplayName: String {
        FirmwareIdentityPresentation(raw: version).displayName
    }
}

struct DeviceConnectionIdentity: Equatable {
    let transport: ConnectionTransport
    let endpoint: String
    let state: ConnectionStatus
}

enum DeviceCapability: String, CaseIterable, Hashable {
    case scan = "HF/LF Scan"
    case cardInformation = "Card Information"
    case em410xEmulation = "EM410x Emulation"
    case hidProxEmulation = "HID Prox Emulation"
    case iclassEmulation = "iCLASS 2K Emulation"
    case iclassKeyCheck = "iCLASS Key Check"
    case deviceStorage = "Device Storage"
    case firmwareManagement = "Firmware Management Eligible"
}

struct DeviceProfile: Equatable {
    let hardware: DeviceHardwareIdentity
    let firmware: DeviceFirmwareIdentity
    let connection: DeviceConnectionIdentity
    let capabilities: Set<DeviceCapability>

    var publicFirmwareName: String {
        if hardware.family == .iCopyX, firmware.version.hasPrefix("v4.23346") {
            return "Internal PM v4.23346 (Frosty Lemon)"
        }
        return firmware.publicDisplayName
    }

    var isFirmwareManagementEligible: Bool {
        hardware.isProxmark5 && connection.transport == .usb && capabilities.contains(.firmwareManagement)
    }
}
