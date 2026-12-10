import Foundation

nonisolated enum FirmwareBuildProcess {
    static func output(_ executable: String, _ arguments: [String], in directory: URL, environment: [String: String]? = nil) throws -> String {
        let process = Process()
        let outputURL = FileManager.default.temporaryDirectory.appending(path: "proxcmd-process-" + UUID().uuidString)
        _ = FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let outputHandle = try FileHandle(forWritingTo: outputURL)
        defer {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
        }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment ?? ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path]
        process.standardOutput = outputHandle
        process.standardError = outputHandle
        try process.run()
        while process.isRunning {
            if Task<Never, Never>.isCancelled {
                process.terminate()
                process.waitUntilExit()
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        try Task<Never, Never>.checkCancellation()
        try outputHandle.synchronize()
        let data = try Data(contentsOf: outputURL)
        let output = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else { throw FirmwarePreparationError.buildDiagnostic(String(output.suffix(3000))) }
        return output
    }

    static func run(_ executable: String, _ arguments: [String], in directory: URL, environment: [String: String]? = nil) throws {
        _ = try output(executable, arguments, in: directory, environment: environment)
    }
}
