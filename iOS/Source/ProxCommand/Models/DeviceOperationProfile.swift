import Foundation

enum DeviceOperationCapability: String, Codable, CaseIterable, Hashable {
    case scan
    case read
    case saveObservation
    case compare
    case terminal
    case keys
    case authenticate
    case protectedRead
    case emulate
    case controlledWrite
    case diagnostics
    case firmwareManagement
    case decoderCredentialRead
}

enum DeviceProfileValidation: String, Codable {
    case validated
    case unverified
}

struct DeviceOperationProfile: Codable, Equatable {
    let identifier: String
    let family: PhysicalDeviceFamily
    let validation: DeviceProfileValidation
    let capabilities: Set<DeviceOperationCapability>
    let clientResourceProfileID: String?
    let firmwareTrack: DeviceFirmwareTrack

    func permits(_ operation: DeviceOperationCapability) -> Bool {
        validation == .validated && capabilities.contains(operation)
    }
}

enum DeviceFirmwareTrack: String, Codable, Hashable {
    case rrgPM5
    case rrgPM3
    case rrgPM3Easy
    case iCopyXFlash
    case none
}

enum DeviceOperationProfiles {
    static let proxmark5 = DeviceOperationProfile(
        identifier: "proxmark5-rrg-usb", family: .proxmark5, validation: .validated,
        capabilities: [.scan, .read, .saveObservation, .compare, .terminal, .keys,
                       .authenticate, .protectedRead, .emulate, .controlledWrite,
                       .diagnostics, .firmwareManagement],
        clientResourceProfileID: "pm5-frosty-lemon", firmwareTrack: .rrgPM5
    )

    static let proxmark3 = DeviceOperationProfile(
        identifier: "proxmark3-512-v4.23346", family: .proxmark3, validation: .validated,
        capabilities: [.scan, .read, .saveObservation, .compare, .terminal, .keys,
                       .authenticate, .protectedRead, .emulate, .controlledWrite, .diagnostics],
        clientResourceProfileID: "pm3-frosty-lemon", firmwareTrack: .rrgPM3
    )

    static let proxmark3Easy = DeviceOperationProfile(
        identifier: "proxmark3-easy-512-unverified", family: .proxmark3Easy, validation: .unverified,
        capabilities: [], clientResourceProfileID: "pm3-easy-matching-client", firmwareTrack: .rrgPM3Easy
    )

    static let iCopyXFlash = DeviceOperationProfile(
        identifier: "icopy-x-flash-pc-mode-v1.1.5", family: .iCopyX, validation: .validated,
        capabilities: [.scan, .read, .saveObservation, .compare, .terminal, .keys,
                       .authenticate, .protectedRead, .emulate, .controlledWrite, .diagnostics],
        clientResourceProfileID: "icopy-x-flash-v1.1.5",
        firmwareTrack: .iCopyXFlash
    )

    static let icsDecoder = DeviceOperationProfile(
        identifier: "ics-decoder-nikola-unverified", family: .icsDecoder, validation: .unverified,
        capabilities: [], clientResourceProfileID: nil, firmwareTrack: .none
    )

    static func profile(for device: DeviceProfile?) -> DeviceOperationProfile? {
        guard let device else { return nil }
        if device.hardware.isProxmark5 { return proxmark5 }
        guard device.hardware.identificationEvidence == .verifiedHardwareVariant else { return nil }
        if device.hardware.family == .iCopyX && device.hardware.model == "iCopy-X" &&
            device.hardware.variant == "Flash" {
            return iCopyXFlash
        }
        guard device.hardware.hasSupportedPM3Memory,
              device.hardware.family == .proxmark,
              device.firmware.version.hasPrefix("v4.23346"),
              device.hardware.model == "Proxmark3" || device.hardware.model == "Proxmark3 Easy" else { return nil }
        return proxmark3
    }
}

struct ClientResourceProfile: Equatable {
    let identifier: String
    let family: PhysicalDeviceFamily
    let rootURL: URL
    let executableName: String
    let requiredDirectories: [String]

    var executableURL: URL { rootURL.appending(path: executableName) }

    func isComplete(fileManager: FileManager = .default) -> Bool {
        guard fileManager.isExecutableFile(atPath: executableURL.path) else { return false }
        return requiredDirectories.allSatisfy { directory in
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: rootURL.appending(path: directory).path,
                                          isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }
}

enum DeviceClientSelection {
    static func client(for device: DeviceOperationProfile,
                       profiles: [ClientResourceProfile]) -> ClientResourceProfile? {
        guard device.validation == .validated, let identifier = device.clientResourceProfileID else { return nil }
        return profiles.first { $0.identifier == identifier && $0.family == device.family && $0.isComplete() }
    }
}
