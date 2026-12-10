import Foundation

enum SecurityToolsContext: Equatable {
    case noCard
    case unsupported
    case needsRead
    case ready

    init(scan: ScanResult?, information: IClassCardInfo?, readMessage: String?) {
        guard let scan, scan.detection == .detected else { self = .noCard; return }
        guard scan.technology == "iCLASS / PicoPass", let csn = scan.primaryIdentifier,
              csn.range(of: #"^(?:[0-9A-Fa-f]{2} ){7}[0-9A-Fa-f]{2}$"#, options: .regularExpression) != nil else {
            self = .unsupported
            return
        }
        self = readMessage == nil && information?.csn == csn ? .ready : .needsRead
    }

    static func dictionaries(_ items: [KeyDictionary]) -> [KeyDictionary] {
        items.filter { $0.family == .iclass && $0.isEnabled && $0.origin != .deviceLocal &&
            $0.keyCount > 0 && $0.keyCount <= 100_000 }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func savedKeys(_ items: [KeyVaultEntry], csn: String?) -> [KeyVaultEntry] {
        guard let csn else { return [] }
        return items.filter { $0.permitsStandardIClassRead &&
            ($0.physicalIdentifier == nil || $0.physicalIdentifier == csn) }
    }
}
