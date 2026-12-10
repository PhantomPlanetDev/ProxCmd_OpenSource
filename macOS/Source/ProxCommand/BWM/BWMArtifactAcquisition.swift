import Foundation

nonisolated struct BWMSourcePlan: Equatable, Sendable {
    let revision: String
    let tag: String?
    let assetURL: URL?
    let assetDigest: String?

    static func resolve(releases: Data, revision: String, tag: String? = nil) throws -> Self {
        guard validRevision(revision) else { throw BWMError.unavailable("The official BWM source revision could not be verified.") }
        if let release = try releaseAsset(releases) {
            guard tag == release.tag else { throw BWMError.unavailable("The BWM release tag was not resolved to its exact source revision.") }
            return Self(revision: revision, tag: tag, assetURL: release.url, assetDigest: release.digest)
        }
        return Self(revision: revision, tag: nil, assetURL: nil, assetDigest: nil)
    }

    static func validRevision(_ value: String) -> Bool { value.count == 40 && value.allSatisfy(\.isHexDigit) }

    static func releaseAsset(_ data: Data) throws -> (tag: String, url: URL, digest: String)? {
        guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw BWMError.unavailable("The official BWM release list could not be read.")
        }
        for release in releases where release["draft"] as? Bool == false && release["prerelease"] as? Bool == false {
            guard let tag = release["tag_name"] as? String, !tag.isEmpty,
                  let assets = release["assets"] as? [[String: Any]] else { continue }
            for asset in assets {
                guard let name = asset["name"] as? String,
                      name == BWMFirmwareImage.filename || (name.hasSuffix(".zip") && name.lowercased().contains("bwm")),
                      let digest = asset["digest"] as? String, digest.hasPrefix("sha256:"), digest.count == 71,
                      digest.dropFirst(7).allSatisfy(\.isHexDigit),
                      let address = asset["browser_download_url"] as? String,
                      let url = URL(string: address), url.scheme == "https", url.host == "github.com",
                      url.path.hasPrefix("/" + BWMArtifactProvenance.repository + "/releases/download/" + tag + "/") else { continue }
                return (tag, url, digest)
            }
        }
        return nil
    }
}

nonisolated enum BWMOfficialBuild {
    static func selectImage(_ entries: [String]) throws -> String {
        guard entries.allSatisfy({ !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") && !$0.contains("\\") }) else {
            throw BWMError.unavailable("The BWM download contains invalid file locations.")
        }
        let matches = entries.filter { URL(fileURLWithPath: $0).lastPathComponent == BWMFirmwareImage.filename }
        guard matches.count == 1 else { throw BWMError.unavailable("The official archive must contain exactly one BWM application image.") }
        return matches[0]
    }
}

nonisolated struct BWMArtifactAcquisition {
    var session = URLSession(configuration: .ephemeral)
    var tools = BWMBuildTools.applicationCache

    func prepare(progress: @escaping @Sendable (String) async -> Void) async throws -> (Data, BWMArtifactProvenance) {
        await progress("Checking official BWM releases")
        let base = "https://api.github.com/repos/" + BWMArtifactProvenance.repository
        let releases = try await request(URL(string: base + "/releases?per_page=100")!)
        let release = try BWMSourcePlan.releaseAsset(releases)
        let ref = release?.tag ?? "master"
        var components = URLComponents(string: base)!
        components.path += "/commits/" + ref
        let commit = try await request(components.url!)
        guard let object = try JSONSerialization.jsonObject(with: commit) as? [String: Any], let revision = object["sha"] as? String else {
            throw BWMError.unavailable("Could not resolve the official BWM source revision.")
        }
        let plan = try BWMSourcePlan.resolve(releases: releases, revision: revision, tag: release?.tag)
        let data: Data
        let digest: String
        if let url = plan.assetURL, let expected = plan.assetDigest {
            await progress("Downloading official release " + ref)
            let archive = try await request(url)
            digest = "sha256:" + BWMFirmwareImage.hash(archive)
            guard digest == expected else { throw BWMError.unavailable("The BWM release download failed its SHA-256 check.") }
            data = url.pathExtension == "zip" ? try await Task.detached { try Self.extract(archive) }.value : archive
        } else {
            await progress("Building official RRG source · " + String(revision.prefix(12)) + " · ESP-IDF " + BWMBuildTools.version + " · ESP32-C2")
            let buildTools = tools
            data = try await Task.detached { try buildTools.build(revision: revision) }.value
            digest = "sha256:" + BWMFirmwareImage.hash(data)
        }
        let image = try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename)
        let provenance = BWMArtifactProvenance(repository: BWMArtifactProvenance.repository,
            workflow: "", runID: 0, artifactID: 0, artifactName: BWMFirmwareImage.filename,
            branch: plan.tag ?? "master", revision: revision, downloadedAt: Date(), artifactDigest: digest,
            image: image, origin: plan.assetURL == nil ? .sourceBuild : .release,
            espIDFVersion: plan.assetURL == nil ? BWMBuildTools.version : nil,
            espIDFRevision: plan.assetURL == nil ? BWMBuildTools.revision : nil,
            target: "esp32c2", releaseURL: plan.assetURL?.absoluteString)
        try provenance.validate()
        return (data, provenance)
    }

    private func request(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request, delegate: BWMSafeRedirect())
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 32_000_000 else {
            throw BWMError.unavailable("The public BWM source or release is unavailable. Try again later.")
        }
        return data
    }

    static func extract(_ data: Data) throws -> Data {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ProxCmd-BWM-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let zip = directory.appending(path: "release.zip")
        try data.write(to: zip)
        let listing = try FirmwareBuildProcess.output("/usr/bin/unzip", ["-Z1", zip.path], in: directory)
        let entry = try BWMOfficialBuild.selectImage(listing.split(separator: "\n").map(String.init))
        let output = directory.appending(path: BWMFirmwareImage.filename)
        let handle = try FileHandle(forWritingTo: { _ = FileManager.default.createFile(atPath: output.path, contents: nil); return output }())
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", zip.path, entry]
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BWMError.unavailable("Could not read the BWM release image.") }
        try handle.synchronize()
        return try BWMFirmwareImage.read(output)
    }
}

nonisolated final class BWMSafeRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme == "https" else { completionHandler(nil); return }
        completionHandler(request)
    }
}
