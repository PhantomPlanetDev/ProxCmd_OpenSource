import Foundation

enum KeyResourceSort: String, CaseIterable, Identifiable {
    case name = "Name"
    case technology = "Technology"
    case newest = "Newest"
    var id: String { rawValue }
}

enum DictionaryGroup: String, CaseIterable, Identifiable {
    case protocolLists = "Protocol Dictionaries"
    case userLists = "User Dictionaries"
    case retained = "Retained Key Resources"
    var id: String { rawValue }

    func contains(_ dictionary: KeyDictionary) -> Bool {
        switch self {
        case .protocolLists: dictionary.origin == .bundledDefault || dictionary.origin == .trustedDownload
        case .userLists: dictionary.origin == .user
        case .retained: dictionary.origin == .recovered || dictionary.origin == .deviceLocal
        }
    }
}

enum KeyResourcePresentation {
    static func dictionaries(_ items: [KeyDictionary], query: String, family: KeyFamily?,
                             origin: KeyDictionaryOrigin?, sort: KeyResourceSort) -> [KeyDictionary] {
        items.filter {
            (family == nil || $0.family == family) && (origin == nil || $0.origin == origin) &&
                matches(query, fields: [$0.name, $0.family.rawValue, $0.origin.rawValue, $0.sourceURL ?? ""])
        }.sorted { left, right in
            if sort == .technology && left.family != right.family {
                return left.family.rawValue < right.family.rawValue
            }
            if sort == .newest && left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    static func savedKeys(_ items: [KeyVaultEntry], query: String, family: KeyFamily?,
                          sort: KeyResourceSort) -> [KeyVaultEntry] {
        items.filter {
            (family == nil || $0.technology == family) && matches(query, fields: [
                $0.name, $0.technology.rawValue, $0.role.rawValue, $0.physicalIdentifier ?? "",
                $0.origin.rawValue, $0.application ?? ""
            ])
        }.sorted { left, right in
            if sort == .technology && left.technology != right.technology {
                return left.technology.rawValue < right.technology.rawValue
            }
            if sort == .newest && left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    static func scope(_ entry: KeyVaultEntry) -> String {
        var parts = [entry.role.rawValue]
        if let sector = entry.sector { parts.append("Sector \(sector)") }
        if let mode = entry.iclassMode { parts.append(mode.title) }
        return parts.joined(separator: " · ")
    }

    static func roles(for family: KeyFamily) -> [KeyRole] {
        switch family {
        case .mifareClassic, .mifarePlus: [.keyA, .keyB, .other]
        case .iclass: [.applicationKey, .other]
        case .desfire: [.masterKey, .applicationKey, .other]
        case .t55xx: [.password, .other]
        case .ultralightC, .ultralightAES: [.other]
        }
    }

    static func keySize(_ family: KeyFamily) -> String {
        family.allowedKeyByteCounts.sorted().map(String.init).joined(separator: "/") + "-byte hex"
    }

    private static func matches(_ query: String, fields: [String]) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || fields.contains { $0.localizedStandardContains(query) }
    }
}
