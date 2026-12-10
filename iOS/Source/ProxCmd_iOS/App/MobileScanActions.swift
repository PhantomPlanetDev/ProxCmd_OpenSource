import Foundation

enum MobileScanAction {
    case blocks(first: Int, last: Int)
    case dump

    static func supportsMemoryRead(_ scan: ScanResult?) -> Bool {
        scan?.detection == .detected && scan?.frequency == .hf &&
            scan?.technology == "iCLASS / PicoPass" && scan?.primaryIdentifier != nil
    }

    func commands(for scan: ScanResult?) throws -> [String] {
        guard Self.supportsMemoryRead(scan) else {
            throw BWMError.unavailable("This credential has no supported block or dump workflow.")
        }
        let commands: [String]
        switch self {
        case .blocks(let first, let last):
            guard (0...255).contains(first), (first...255).contains(last) else {
                throw BWMError.unavailable("Choose a valid block range from 0 to 255.")
            }
            commands = (first...last).map { "hf iclass rdbl --blk \($0) -v" }
        case .dump:
            commands = ["hf iclass dump --ns"]
        }
        return try commands.map { try MobileCommandGate.validate($0, readOnly: true) }
    }
}

struct MobileScanEvidence {
    private(set) var hasOperation = false
    private(set) var output = ""
    private(set) var scanOutput = ""
    private(set) var readOutput = ""
    private(set) var blockOutput = ""
    private(set) var summary: String?
    private(set) var capture: DeepCapture?

    mutating func begin() { hasOperation = true; output = ""; readOutput = ""; blockOutput = ""; summary = nil; capture = nil }

    mutating func record(_ result: NativeCommandResult, isRead: Bool) {
        hasOperation = true
        if !output.isEmpty && !result.output.isEmpty { output += "\n" }
        output += result.output
        if isRead {
            if !readOutput.isEmpty && !result.output.isEmpty { readOutput += "\n" }
            readOutput += result.output
        } else {
            if !scanOutput.isEmpty && !result.output.isEmpty { scanOutput += "\n" }
            scanOutput += result.output
        }
    }

    mutating func finishBlocks(completed: Int, requested: Int, cancelled: Bool) {
        blockOutput = output
        summary = cancelled ? "Block read stopped. \(completed) of \(requested) blocks read." :
            "\(completed) of \(requested) blocks read. Unreadable blocks remain unavailable."
    }

    mutating func finishDump(_ result: NativeCommandResult, expectedCSN: String) {
        let parsed = result.status == 0 && !result.cancelled ?
            IClassDumpParser.parse(result.output, expectedCSN: expectedCSN, family: .proxmark5) : nil
        if let parsed { capture = parsed }
        if result.cancelled { summary = "Dump stopped. No complete dump verified." }
        else if result.status != 0 { summary = "Dump did not complete. See Raw Output." }
        else if let parsed {
            summary = "\(parsed.regions.count) blocks captured · Partial coverage. Protected or unread areas are not verified."
        } else { summary = "No matching block data verified. See Raw Output." }
    }
}
