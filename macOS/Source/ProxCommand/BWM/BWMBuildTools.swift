import Foundation

nonisolated struct BWMBuildTools: Sendable {
    static let version = "5.5.2"
    static let revision = "30aaf64524299d3bde422ca9a2848090d1bc5d0f"
    static let repository = "https://github.com/espressif/esp-idf.git"
    let root: URL
    var idf: URL { root.appending(path: "esp-idf-v" + Self.version) }
    var tools: URL { root.appending(path: "tools") }
    static var applicationCache: Self {
        Self(root: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "ProxCmdCommunity/BWM"))
    }

    static func validateVersion(_ output: String) throws {
        guard output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last == "ESP-IDF v" + version else {
            throw BWMError.unavailable("ESP-IDF v\(version) is required. Choose Download Build Tools to prepare it.")
        }
    }

    private var environment: [String: String] {
        ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
         "IDF_TOOLS_PATH": tools.path, "IDF_GITHUB_ASSETS": "dl.espressif.com/github_assets", "IDF_PYTHON_CHECK_CONSTRAINTS": "yes",
         "PYTHONNOUSERSITE": "1", "GIT_TERMINAL_PROMPT": "0"]
    }

    func detect() throws -> URL {
        var candidates = [idf]
        if let path = ProcessInfo.processInfo.environment["IDF_PATH"] { candidates.insert(URL(fileURLWithPath: path), at: 0) }
        candidates.append(FileManager.default.homeDirectoryForCurrentUser.appending(path: "esp/esp-idf"))
        for candidate in candidates {
            if (try? verify(candidate)) != nil { return candidate }
        }
        throw BWMError.unavailable("ESP-IDF v\(Self.version) build tools are needed. Download Build Tools first.")
    }

    private func verify(_ directory: URL) throws {
        let actual = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: directory).trimmingCharacters(in: .whitespacesAndNewlines)
        guard actual == Self.revision else { throw BWMError.unavailable("The ESP-IDF revision does not match v\(Self.version).") }
        let dirty = try FirmwareBuildProcess.output("/usr/bin/git", ["status", "--porcelain", "--untracked-files=no"], in: directory)
        guard dirty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BWMError.unavailable("ESP-IDF source has local changes; use the managed build tools.") }
        try Self.validateVersion(runIDF(directory, arguments: ["--version"], in: directory))
        _ = try runIDF(directory, arguments: ["--help"], in: directory)
        _ = try FirmwareBuildProcess.output("/bin/bash", ["-c", "source \"$1/export.sh\" >/dev/null && cmake --version && ninja --version", "proxcmd-bwm", directory.path], in: directory, environment: buildEnvironment(for: directory))
    }

    func acquire() throws -> URL {
        if let existing = try? detect() { return existing }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: idf.path) {
            let staging = root.appending(path: ".idf-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FirmwareBuildProcess.run("/usr/bin/git", ["clone", "--depth", "1", "--branch", "v" + Self.version, Self.repository, staging.path], in: root, environment: environment)
            let actual = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: staging).trimmingCharacters(in: .whitespacesAndNewlines)
            guard actual == Self.revision else { throw BWMError.unavailable("Official ESP-IDF tag changed; preparation stopped.") }
            try FirmwareBuildProcess.run("/usr/bin/git", ["submodule", "update", "--init", "--recursive", "--depth", "1"], in: staging, environment: environment)
            try FileManager.default.moveItem(at: staging, to: idf)
        }
        let actual = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: idf).trimmingCharacters(in: .whitespacesAndNewlines)
        guard actual == Self.revision else { throw BWMError.unavailable("Managed ESP-IDF source revision changed.") }
        let dirty = try FirmwareBuildProcess.output("/usr/bin/git", ["status", "--porcelain", "--untracked-files=no"], in: idf)
        guard dirty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BWMError.unavailable("Managed ESP-IDF source has changed.") }
        try FirmwareBuildProcess.run("/usr/bin/python3", [idf.appending(path: "tools/idf_tools.py").path, "install", "--targets", "esp32c2"], in: idf, environment: environment)
        try FirmwareBuildProcess.run("/usr/bin/python3", [idf.appending(path: "tools/idf_tools.py").path, "install", "cmake", "ninja"], in: idf, environment: environment)
        try FirmwareBuildProcess.run("/usr/bin/python3", [idf.appending(path: "tools/idf_tools.py").path, "install-python-env", "--features", "core"], in: idf, environment: environment)
        try verify(idf)
        return idf
    }

    func build(revision: String) throws -> Data {
        guard BWMSourcePlan.validRevision(revision) else { throw BWMError.unavailable("BWM source revision is invalid.") }
        let compiler = try detect()
        let source = root.appending(path: "sources/" + revision)
        let manager = FileManager.default
        try manager.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: source.path) {
            let staging = source.deletingLastPathComponent().appending(path: ".source-" + UUID().uuidString)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }
            try FirmwareBuildProcess.run("/usr/bin/git", ["init", "--quiet"], in: staging)
            try FirmwareBuildProcess.run("/usr/bin/git", ["remote", "add", "origin", "https://github.com/" + BWMArtifactProvenance.repository + ".git"], in: staging)
            try FirmwareBuildProcess.run("/usr/bin/git", ["fetch", "--depth", "1", "origin", revision], in: staging, environment: environment)
            try FirmwareBuildProcess.run("/usr/bin/git", ["checkout", "--detach", "FETCH_HEAD"], in: staging)
            try manager.moveItem(at: staging, to: source)
        }
        let actual = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: source).trimmingCharacters(in: .whitespacesAndNewlines)
        let dirty = try FirmwareBuildProcess.output("/usr/bin/git", ["status", "--porcelain", "--untracked-files=no"], in: source).trimmingCharacters(in: .whitespacesAndNewlines)
        guard actual == revision, dirty.isEmpty else { throw BWMError.unavailable("Cached BWM source differs from its pinned revision.") }
        let workspace = root.appending(path: "build-" + UUID().uuidString)
        defer { try? manager.removeItem(at: workspace) }
        try manager.copyItem(at: source, to: workspace)
        _ = try runIDF(compiler, arguments: ["set-target", "esp32c2"], in: workspace)
        _ = try runIDF(compiler, arguments: ["build"], in: workspace)
        let configuration = try String(contentsOf: workspace.appending(path: "sdkconfig"), encoding: .utf8)
        guard configuration.contains("CONFIG_IDF_TARGET=\"esp32c2\"") else { throw BWMError.unavailable("BWM build target is not ESP32-C2.") }
        let data = try BWMFirmwareImage.read(workspace.appending(path: "build/" + BWMFirmwareImage.filename))
        _ = try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename)
        return data
    }

    private func buildEnvironment(for directory: URL) -> [String: String] {
        var result = environment
        if directory != idf {
            result["IDF_TOOLS_PATH"] = ProcessInfo.processInfo.environment["IDF_TOOLS_PATH"] ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".espressif").path
        }
        return result
    }

    private func runIDF(_ directory: URL, arguments: [String], in working: URL) throws -> String {
        try FirmwareBuildProcess.output("/bin/bash", ["-c", "source \"$1/export.sh\" >/dev/null && shift && python \"$IDF_PATH/tools/idf.py\" \"$@\"", "proxcmd-bwm", directory.path] + arguments, in: working, environment: buildEnvironment(for: directory))
    }
}
