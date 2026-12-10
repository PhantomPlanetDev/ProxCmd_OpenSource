import Foundation

enum DeepCaptureCoverage: String, Codable {
    case partial = "Partial"
    case complete = "Complete"
}

struct DeepCaptureRegion: Codable, Equatable, Identifiable {
    let address: Int
    let bytes: [UInt8]
    var id: Int { address }
}

struct DeepCapture: Codable, Equatable, Identifiable {
    let id: UUID
    let technology: String
    let physicalIdentifier: String
    let commandID: String
    let captureType: String
    let authenticated: Bool?
    let coverage: DeepCaptureCoverage
    let regions: [DeepCaptureRegion]
    let readerFamily: PhysicalDeviceFamily
    let timestamp: Date
    let rawOutput: String
    var imageData: Data? = nil
}

enum DeepCaptureAvailability {
    static func canCapture(scan: ScanResult?, read: IClassCardInfo?,
                           profile: DeviceOperationProfile?) -> Bool {
        guard profile?.family == .proxmark5, profile?.permits(.read) == true,
              scan?.detection == .detected,
              scan?.technology == "iCLASS / PicoPass",
              let identifier = scan?.primaryIdentifier,
              !identifier.isEmpty,
              read?.csn == identifier else { return false }
        return true
    }
}

enum CaptureDepth: Int, CaseIterable {
    case identified
    case read
    case deepData

    static func current(scan: ScanResult?, readSucceeded: Bool,
                        capture: DeepCapture?) -> Self? {
        guard scan?.detection == .detected, scan?.technology != nil else { return nil }
        if readSucceeded, capture != nil { return .deepData }
        return readSucceeded ? .read : .identified
    }

    static func saved(_ card: SavedCard, captures: [DeepCapture]) -> Self {
        let hasRead = card.readInformation != nil || card.basicReadInformation != nil ||
            card.hidReadInformation != nil
        return hasRead && !captures.isEmpty ? .deepData : hasRead ? .read : .identified
    }
}
