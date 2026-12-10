import Foundation

struct ARMToolchainDistribution: Equatable {
    let architecture: String
    let version: String
    let url: URL
    let sha256: String

    static func selected(for architecture: String) throws -> Self {
        let base = "https://armkeil.blob.core.windows.net/developer/Files/downloads/gnu/13.3.rel1/binrel/"
        switch architecture {
        case "arm64":
            return Self(architecture: architecture, version: "13.3.Rel1", url: URL(string: base + "arm-gnu-toolchain-13.3.rel1-darwin-arm64-arm-none-eabi.tar.xz")!, sha256: "fb6921db95d345dc7e5e487dd43b745e3a5b4d5c0c7ca4f707347148760317b4")
        case "x86_64":
            return Self(architecture: architecture, version: "13.3.Rel1", url: URL(string: base + "arm-gnu-toolchain-13.3.rel1-darwin-x86_64-arm-none-eabi.tar.xz")!, sha256: "1ab00742d1ed0926e6f227df39d767f8efab46f5250505c29cb81f548222d794")
        default:
            throw FirmwarePreparationError.unsupportedArchitecture
        }
    }
}

struct ManagedARMToolchain {
    let root: URL
    let architecture: String

    static func crossPrefix(for compiler: URL) throws -> String {
        guard compiler.lastPathComponent == "arm-none-eabi-gcc", compiler.path.contains("/ARM-GNU/") else {
            throw FirmwarePreparationError.toolchainUnavailable
        }
        return compiler.deletingLastPathComponent().appending(path: "arm-none-eabi-").path
    }

    static func buildFacingCompiler(canonical compiler: URL, in workspace: URL) throws -> URL {
        guard !workspace.path.contains(" "), compiler.lastPathComponent == "arm-none-eabi-gcc" else {
            throw FirmwarePreparationError.toolchainUnavailable
        }
        let installed = compiler.deletingLastPathComponent().deletingLastPathComponent()
        let alias = workspace.appending(path: "ARM-GNU")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: installed)
        let linkedCompiler = alias.appending(path: "bin/arm-none-eabi-gcc")
        guard linkedCompiler.resolvingSymlinksInPath().standardizedFileURL == compiler.standardizedFileURL,
              FileManager.default.isExecutableFile(atPath: linkedCompiler.path) else {
            throw FirmwarePreparationError.toolchainUnavailable
        }
        return linkedCompiler
    }

    static func verifyArchive(_ archive: URL, distribution: ARMToolchainDistribution) throws {
        guard try LocalFirmwareManifest.sha256(of: archive) == distribution.sha256 else {
            throw FirmwarePreparationError.toolchainIntegrityFailed
        }
    }

    static var applicationSupport: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(root: base.appending(path: "ProxCmdCommunity/Build Tools/ARM-GNU"), architecture: ProcessInfo.processInfo.machineHardwareName)
    }

    func acquire() async throws -> URL {
        let distribution = try ARMToolchainDistribution.selected(for: architecture)
        let manager = FileManager.default
        let destination = root.appending(path: distribution.version).appending(path: architecture)
        let marker = destination.appending(path: "verified-sha256.txt")
        if let recorded = try? String(contentsOf: marker, encoding: .utf8), recorded == distribution.sha256 {
            let compiler = try compilerURL(in: destination)
            try verifyCompiler(compiler, distribution: distribution)
            return compiler
        }
        let staging = root.appending(path: ".staging-" + UUID().uuidString)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        let archive = staging.appending(path: "toolchain.tar.xz")
        let (download, response) = try await URLSession.shared.download(from: distribution.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FirmwarePreparationError.toolchainUnavailable }
        try manager.moveItem(at: download, to: archive)
        try Self.verifyArchive(archive, distribution: distribution)
        let extracted = staging.appending(path: "extracted")
        try manager.createDirectory(at: extracted, withIntermediateDirectories: true)
        try FirmwareBuildProcess.run("/usr/bin/tar", ["-xJf", archive.path, "-C", extracted.path], in: staging)
        let children = try manager.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)
        guard children.count == 1 else { throw FirmwarePreparationError.toolchainIntegrityFailed }
        let compiler = try compilerURL(in: children[0])
        try verifyCompiler(compiler, distribution: distribution)
        try Data(distribution.sha256.utf8).write(to: children[0].appending(path: "verified-sha256.txt"), options: .atomic)
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: children[0], to: destination)
        return try compilerURL(in: destination)
    }

    private func compilerURL(in directory: URL) throws -> URL {
        let compiler = directory.appending(path: "bin/arm-none-eabi-gcc")
        guard FileManager.default.isExecutableFile(atPath: compiler.path) else {
            throw FirmwarePreparationError.toolchainUnavailable
        }
        return compiler
    }

    private func verifyCompiler(_ compiler: URL, distribution: ARMToolchainDistribution) throws {
        let output = try FirmwareBuildProcess.output(compiler.path, ["--version"], in: compiler.deletingLastPathComponent())
        guard output.contains("13.3") else { throw FirmwarePreparationError.toolchainIntegrityFailed }
        let file = try FirmwareBuildProcess.output("/usr/bin/file", [compiler.path], in: compiler.deletingLastPathComponent())
        guard file.contains(distribution.architecture == "arm64" ? "arm64" : "x86_64") else {
            throw FirmwarePreparationError.toolchainIntegrityFailed
        }
    }
}

extension ProcessInfo {
    var machineHardwareName: String {
        var value = utsname()
        uname(&value)
        let capacity = MemoryLayout.size(ofValue: value.machine)
        return withUnsafePointer(to: &value.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }
}
