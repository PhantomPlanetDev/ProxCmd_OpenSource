import CryptoKit
import Foundation

nonisolated struct BWMFirmwareImage: Codable, Equatable, Sendable {
    static let filename = "proxmark5_ble_wifi_module.bin"
    static let maximumSize = 0x1D0000
    let version: String
    let project: String
    let size: Int
    let sha256: String

    static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (288...maximumSize).contains(size), url.lastPathComponent == filename else {
            throw BWMError.unavailable("Select the regular ESP32-C2 application file, not a merged image or link.")
        }
        return try Data(contentsOf: url)
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func validate(_ data: Data, filename: String) throws -> Self {
        func reject() -> BWMError { .unavailable("Not a valid ESP32-C2 BWM application image. Merged, bootloader and partition images cannot be used.") }
        let bytes = [UInt8](data)
        guard filename == Self.filename, (288...maximumSize).contains(bytes.count), bytes[0] == 0xE9,
              (1...16).contains(bytes[1]), bytes[12] == 0x0C, bytes[13] == 0,
              bytes[23] <= 1 else { throw reject() }
        func word(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        guard word(32) == 0xABCD5432, word(28) >= 256 else { throw reject() }
        func string(_ offset: Int) -> String? {
            let field = bytes[offset..<(offset + 32)]
            guard let end = field.firstIndex(of: 0), end > offset,
                  let value = String(bytes: bytes[offset..<end], encoding: .utf8),
                  value.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) else { return nil }
            return value
        }
        guard let version = string(48), let project = string(80), project == "proxmark5_ble_wifi_module" else { throw reject() }
        var offset = 24
        var checksum: UInt8 = 0xEF
        for _ in 0..<bytes[1] {
            guard offset + 8 <= bytes.count else { throw reject() }
            let length = word(offset + 4)
            offset += 8
            guard length > 0, length <= bytes.count - offset else { throw reject() }
            for byte in bytes[offset..<(offset + length)] { checksum ^= byte }
            offset += length
        }
        let checksumOffset = ((offset + 16) / 16) * 16 - 1
        guard checksumOffset < bytes.count, bytes[checksumOffset] == checksum,
              bytes[offset..<checksumOffset].allSatisfy({ $0 == 0 }) else { throw reject() }
        let end = checksumOffset + 1
        if bytes[23] == 1 {
            guard bytes.count == end + 32,
                  Data(bytes[end...]) == Data(SHA256.hash(data: Data(bytes[..<end]))) else { throw reject() }
        } else if bytes.count != end { throw reject() }
        return Self(version: version, project: project, size: bytes.count, sha256: hash(data))
    }
}

nonisolated struct BWMArtifactProvenance: Codable, Equatable, Sendable {
    static let repository = "RfidResearchGroup/Proxmark5_BWM_esp32"
    static let workflow = ".github/workflows/esp-idf-build.yml"
    let repository: String
    let workflow: String
    let runID: Int64
    let artifactID: Int64
    let artifactName: String
    let branch: String
    let revision: String
    let downloadedAt: Date
    let artifactDigest: String
    let image: BWMFirmwareImage
    enum Origin: String, Codable, Sendable { case sourceBuild, release }
    var origin: Origin? = nil
    var espIDFVersion: String? = nil
    var espIDFRevision: String? = nil
    var target: String? = nil
    var releaseURL: String? = nil
    var storageID: String { origin == nil ? String(artifactID) : revision + "-" + image.sha256 }
    var sourceDescription: String {
        switch origin {
        case .sourceBuild: "Built locally from official RRG source"
        case .release: "Official RRG release · " + branch
        case nil: "Previously downloaded official CI artifact"
        }
    }

    func validate() throws {
        if let origin {
            guard repository == Self.repository, BWMSourcePlan.validRevision(revision), target == "esp32c2",
                  artifactName == BWMFirmwareImage.filename, artifactDigest.hasPrefix("sha256:"),
                  artifactDigest.count == 71, artifactDigest.dropFirst(7).allSatisfy(\.isHexDigit) else {
                throw BWMError.unavailable("BWM source and image provenance could not be verified.")
            }
            if origin == .sourceBuild {
                guard branch == "master", espIDFVersion == BWMBuildTools.version,
                      espIDFRevision == BWMBuildTools.revision,
                      artifactDigest == "sha256:" + image.sha256 else {
                    throw BWMError.unavailable("The BWM build tools or image do not match the recorded source build.")
                }
            } else {
                guard let releaseURL, let url = URL(string: releaseURL), url.scheme == "https", url.host == "github.com",
                      url.path.hasPrefix("/" + Self.repository + "/releases/download/" + branch + "/") else {
                    throw BWMError.unavailable("The BWM package is not an identified official release asset.")
                }
            }
            return
        }
        guard repository == Self.repository, workflow == Self.workflow, runID > 0, artifactID > 0,
              artifactName == "proxmark5_bwm_master", branch == "master", revision.count == 40,
              revision.allSatisfy(\.isHexDigit), artifactDigest.hasPrefix("sha256:"),
              artifactDigest.count == 71, artifactDigest.dropFirst(7).allSatisfy(\.isHexDigit) else {
            throw BWMError.unavailable("The BWM download is missing official source details and cannot be used.")
        }
    }
}

struct BWMFirmwarePackage: Equatable {
    let directory: URL
    let provenance: BWMArtifactProvenance
    var imageURL: URL { directory.appending(path: BWMFirmwareImage.filename) }
    func verify() throws {
        try provenance.validate()
        guard try BWMFirmwareImage.validate(BWMFirmwareImage.read(imageURL), filename: imageURL.lastPathComponent) == provenance.image else {
            throw BWMError.unavailable("BWM download integrity changed. Download it again.")
        }
    }
}

struct BWMFirmwareStore {
    let root: URL
    static var applicationSupport: Self {
        Self(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Device Runtimes/Proxmark5/BWM"))
    }
    func load() -> BWMFirmwarePackage? {
        guard let data = try? Data(contentsOf: root.appending(path: "selected.json")),
              let id = (try? JSONDecoder().decode(String.self, from: data)) ?? (try? JSONDecoder().decode(Int64.self, from: data)).map(String.init),
              !id.isEmpty, id.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return nil }
        let directory = root.appending(path: id)
        guard let data = try? Data(contentsOf: directory.appending(path: "provenance.json")),
              let provenance = try? JSONDecoder().decode(BWMArtifactProvenance.self, from: data) else { return nil }
        let package = BWMFirmwarePackage(directory: directory, provenance: provenance)
        return (try? package.verify()) == nil ? nil : package
    }
    func save(_ data: Data, provenance: BWMArtifactProvenance) throws -> BWMFirmwarePackage {
        try provenance.validate()
        guard try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename) == provenance.image else {
            throw BWMError.unavailable("The BWM image failed its integrity check. Download it again.")
        }
        let directory = root.appending(path: provenance.storageID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: BWMFirmwareImage.filename), options: .atomic)
        try JSONEncoder().encode(provenance).write(to: directory.appending(path: "provenance.json"), options: .atomic)
        let package = BWMFirmwarePackage(directory: directory, provenance: provenance)
        try package.verify()
        try JSONEncoder().encode(provenance.storageID).write(to: root.appending(path: "selected.json"), options: .atomic)
        return package
    }
    func delete(_ package: BWMFirmwarePackage, reserved: Bool) throws {
        guard !reserved, package.directory.standardizedFileURL == root.appending(path: package.provenance.storageID).standardizedFileURL else {
            throw BWMError.unavailable("The BWM package is in use.")
        }
        try FileManager.default.removeItem(at: package.directory)
        if load() == nil { try? FileManager.default.removeItem(at: root.appending(path: "selected.json")) }
    }
}
