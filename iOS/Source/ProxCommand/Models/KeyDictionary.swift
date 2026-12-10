import Foundation

enum KeyFamily: String, Codable, CaseIterable, Identifiable {
    case iclass = "iCLASS / PicoPass"
    case mifareClassic = "MIFARE Classic"
    case mifarePlus = "MIFARE Plus"
    case ultralightC = "MIFARE Ultralight C"
    case ultralightAES = "MIFARE Ultralight AES"
    case desfire = "MIFARE DESFire"
    case t55xx = "T55xx"

    var id: String { rawValue }

    var keyBytes: Int {
        switch self {
        case .iclass: 8
        case .mifareClassic: 6
        case .mifarePlus, .ultralightC, .ultralightAES, .desfire: 16
        case .t55xx: 4
        }
    }

    var allowedKeyByteCounts: Set<Int> {
        self == .desfire ? [8, 16, 24] : [keyBytes]
    }
}

enum KeyDictionaryOrigin: String, Codable {
    case bundledDefault = "Bundled default"
    case user = "User"
    case trustedDownload = "Trusted download"
    case recovered = "Recovered"
    case deviceLocal = "Device-local"
}

struct KeyDictionary: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let family: KeyFamily
    let origin: KeyDictionaryOrigin
    let version: String?
    let upstreamRevision: String?
    let sha256: String
    let keyCount: Int
    let fileName: String
    let cardID: UUID?
    let deviceIdentifier: String?
    let createdAt: Date
    var sourceCSN: String? = nil
    var sourceDictionaryID: UUID? = nil
    var sourceURL: String? = nil
    var invalidLineCount: Int? = nil
    var duplicateKeyCount: Int? = nil
    var enabled: Bool? = nil

    var iclassMode: IClassKeyCheckMode? = nil

    var checkMode: IClassKeyCheckMode {
        if origin == .trustedDownload, let source = CuratedDictionaryCatalog.sources.first(where: {
            $0.sourceURL.absoluteString == sourceURL && $0.sha256 == sha256 && $0.family == family
        }), let mode = source.iclassMode { return mode }
        return iclassMode ?? .standard
    }

    var canRemoveLocalCopy: Bool { origin == .user || origin == .trustedDownload }

    var isEnabled: Bool { enabled ?? true }
}
