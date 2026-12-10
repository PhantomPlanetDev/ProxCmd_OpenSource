enum CommandCategory: String {
    case device = "Device"
    case scan = "Scan"
    case cardInfo = "Card Information"
}

enum CommandRisk: String {
    case readOnly = "Read Only"
    case activeSecurity = "Active/Security"
    case write = "Write"
}

enum DeviceCommand: String, CaseIterable, Identifiable {
    case version
    case hfSearch
    case lfSearch
    case iclassInfo
    case iclassDump
    case iso14443AInfo
    case em410xReader

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .version: "Device Info"
        case .hfSearch: "HF Scan"
        case .lfSearch: "LF Scan"
        case .iclassInfo: "Read Card"
        case .iclassDump: "Capture More Data"
        case .iso14443AInfo, .em410xReader: "Read Card"
        }
    }

    var pm5Command: String {
        switch self {
        case .version: "hw version"
        case .hfSearch: "hf search"
        case .lfSearch: "lf search"
        case .iclassInfo: "hf iclass info"
        case .iclassDump: "hf iclass dump --ns"
        case .iso14443AInfo: "hf 14a info"
        case .em410xReader: "lf em 410x reader"
        }
    }

    var category: CommandCategory {
        switch self {
        case .version: .device
        case .hfSearch, .lfSearch: .scan
        case .iclassInfo, .iclassDump, .iso14443AInfo, .em410xReader: .cardInfo
        }
    }
    var risk: CommandRisk { .readOnly }
}
