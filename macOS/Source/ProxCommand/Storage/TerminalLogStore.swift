import Foundation

struct TerminalLogStore {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Logs")
    }

    func save(_ rawOutput: String, at date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let timestamp = ISO8601DateFormatter().string(from: date).replacingOccurrences(of: ":", with: "-")
        let name = "terminal-" + timestamp + "-" + UUID().uuidString.prefix(8) + ".txt"
        let file = directory.appending(path: name)
        try rawOutput.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func export(_ rawOutput: String, to destination: URL) throws {
        try rawOutput.write(to: destination, atomically: true, encoding: .utf8)
    }
}
