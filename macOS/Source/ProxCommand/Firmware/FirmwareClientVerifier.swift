import Foundation

protocol FirmwareClientVerifying {
    func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws
}

struct LocalFirmwareClientVerifier: FirmwareClientVerifying {
    var approvedSources: [FirmwareSourceIdentity] = [.supported]

    static func matches(_ output: String, set: FirmwareCompatibilitySet, sourceChecksum: String, allowUndecided: Bool = false) -> Bool {
        let lines = output.components(separatedBy: .newlines).filter { $0.hasPrefix("Client: ") }
        guard lines.count == 1 else { return false }
        let fields = lines[0].split(whereSeparator: \.isWhitespace)
        let expectedVersion = set.developmentDescription ?? set.requiredClientVersion.description
        guard fields.count >= 3,
              fields[0] == "Client:",
              ["Iceman/master/", "Iceman/HEAD/"].contains(where: {
                  fields[1] == $0 + expectedVersion || (allowUndecided && fields[1] == $0 + expectedVersion + "-suspect")
              }), let reportedChecksum = Self.sourceChecksum(in: fields) else { return false }
        return sourceChecksum.count == 9 && sourceChecksum.allSatisfy(\.isHexDigit) &&
            reportedChecksum.lowercased() == sourceChecksum.lowercased()
    }

    func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
        try runtime.manifest.verify(in: runtime.directory, set: set, approvedSources: approvedSources)
        let executable = runtime.clientURL
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw FirmwarePreparationError.clientVerificationFailed
        }
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["--version"]
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let expectedChecksum = runtime.manifest.clientSourceChecksum ??
                runtime.manifest.clientBuildOutput.flatMap { Self.sourceChecksum(from: $0, set: set) }
            guard process.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8),
                  let expectedChecksum,
                  Self.matches(text, set: set, sourceChecksum: expectedChecksum, allowUndecided: runtime.manifest.trackedSourceClean == true) else {
                throw FirmwarePreparationError.clientVerificationFailed
            }
        } catch {
            throw FirmwarePreparationError.clientVerificationFailed
        }
    }

    private static func sourceChecksum(from output: String, set: FirmwareCompatibilitySet) -> String? {
        let lines = output.components(separatedBy: .newlines).filter { $0.hasPrefix("Client: ") }
        guard lines.count == 1 else { return nil }
        let fields = lines[0].split(whereSeparator: \.isWhitespace)
        let expectedVersion = set.developmentDescription ?? set.requiredClientVersion.description
        guard fields.count >= 3,
              ["Iceman/master/", "Iceman/HEAD/"].contains(where: {
                  fields[1] == $0 + expectedVersion
              }) else { return nil }
        return sourceChecksum(in: fields)
    }

    private static func sourceChecksum(in fields: [Substring]) -> String? {
        let index: Int
        if fields.count >= 5 {
            let date = fields[2].split(separator: "-")
            let time = fields[3].split(separator: ":")
            let dated = date.count == 3 && date.map(\.count) == [4, 2, 2] &&
                date.allSatisfy { $0.allSatisfy(\.isNumber) } &&
                time.count == 3 && time.map(\.count) == [2, 2, 2] &&
                time.allSatisfy { $0.allSatisfy(\.isNumber) }
            index = dated ? 4 : 2
        } else {
            index = 2
        }
        let checksum = String(fields[index])
        return checksum.count == 9 && checksum.allSatisfy(\.isHexDigit) ? checksum : nil
    }
}

struct FirmwareRuntimeActivator {
    let store: FirmwareRuntimeStore
    let verifier: any FirmwareClientVerifying

    func activate(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws -> ActivatedFirmwareRuntime {
        try verifier.verify(runtime, set: set)
        try store.activate(runtime, set: set)
        return ActivatedFirmwareRuntime(runtime: runtime, store: store)
    }
}

struct ActivatedFirmwareRuntime {
    let runtime: InstalledFirmwareRuntime
    let store: FirmwareRuntimeStore

    fileprivate init(runtime: InstalledFirmwareRuntime, store: FirmwareRuntimeStore) {
        self.runtime = runtime
        self.store = store
    }

    func verify(set: FirmwareCompatibilitySet) throws {
        guard let active = try store.active(set: set),
              active.directory.standardizedFileURL == runtime.directory.standardizedFileURL else {
            throw FirmwarePreparationError.runtimeActivationFailed
        }
        try runtime.manifest.verify(in: runtime.directory, set: set, approvedSources: store.approvedSources)
    }
}
