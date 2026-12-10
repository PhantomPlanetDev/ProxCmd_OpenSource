import Foundation

struct ManagedLZ4 {
    let root: URL

    static let repository = "https://android.googlesource.com/platform/external/lz4"
    static let tag = "platform-tools-30.0.2"
    static let revision = "83e222f183515e3d40e49734d475ffdb61e7f628"

    static var applicationSupport: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(root: base.appending(path: "ProxCmdCommunity/Build Tools/LZ4"))
    }

    func build(in workspace: URL) throws -> URL {
        guard !workspace.path.contains(" ") else { throw FirmwarePreparationError.buildFailed }
        let source = try verifiedSource()
        let working = workspace.appending(path: "managed-lz4")
        try FileManager.default.copyItem(at: source, to: working)
        try FirmwareBuildProcess.run("/usr/bin/make", ["-C", "lib", "CC=/usr/bin/clang", "CXX=/usr/bin/clang++", "AR=/usr/bin/ar", "RANLIB=/usr/bin/ranlib", "liblz4.a"], in: working)
        let library = working.appending(path: "lib/liblz4.a")
        guard FileManager.default.fileExists(atPath: library.path),
              FileManager.default.fileExists(atPath: working.appending(path: "lib/lz4frame.h").path) else {
            throw FirmwarePreparationError.missingComponent
        }
        return working.appending(path: "lib")
    }

    private func verifiedSource() throws -> URL {
        let manager = FileManager.default
        let destination = root.appending(path: Self.tag).appending(path: Self.revision)
        if !manager.fileExists(atPath: destination.appending(path: ".git").path) {
            let staging = root.appending(path: ".staging-" + UUID().uuidString)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }
            let cloned = staging.appending(path: "source")
            try FirmwareBuildProcess.run("/usr/bin/git", ["clone", "--depth", "1", "--branch", Self.tag, Self.repository, cloned.path], in: staging)
            try verifyRevision(at: cloned)
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
            try manager.moveItem(at: cloned, to: destination)
        }
        try verifyRevision(at: destination)
        return destination
    }

    private func verifyRevision(at source: URL) throws {
        let revision = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: source)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard revision == Self.revision,
              FileManager.default.fileExists(atPath: source.appending(path: "lib/lz4frame.h").path),
              FileManager.default.fileExists(atPath: source.appending(path: "lib/Makefile").path) else {
            throw FirmwarePreparationError.integrityMismatch
        }
    }
}
