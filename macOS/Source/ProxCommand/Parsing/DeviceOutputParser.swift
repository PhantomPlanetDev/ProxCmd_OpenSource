import Foundation

struct DeviceOutputParser {
    private var pending = Data()

    mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let end = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let next = pending.index(after: end)
            if pending[end] == 13, next == pending.endIndex { break }
            let isCRLF = pending[end] == 13 && pending[next] == 10
            lines.append(String(decoding: pending[..<end], as: UTF8.self))
            pending.removeSubrange(pending.startIndex..<(isCRLF ? pending.index(after: next) : next))
        }
        if pending.count > 65_536 {
            lines.append(String(decoding: pending, as: UTF8.self))
            pending.removeAll()
        }
        return lines
    }

    mutating func finish() -> String {
        defer { pending.removeAll() }
        return String(decoding: pending, as: UTF8.self)
    }
}
