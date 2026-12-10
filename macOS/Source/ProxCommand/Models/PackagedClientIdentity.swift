import CryptoKit
import Foundation

struct PackagedClientIdentity: Equatable {
    let release: String
    let version: String
    let capabilitiesVersion: Int
    let sourceRevision: String
    let executableSHA256: String

    var compactName: String { "\(release) · \(version) · r\(capabilitiesVersion)" }
    var shortSourceRevision: String { String(sourceRevision.prefix(9)) }

    func matches(runtimeVersion: String?) -> Bool {
        guard let runtimeVersion else { return false }
        let components = runtimeVersion.split(separator: "/")
        guard components.count == 3, components[0] == "Iceman" else { return false }
        return components[2] == Substring(version)
    }

    static let bundled: PackagedClientIdentity? = {
        guard let executable = ClientLocation.bundledURL else { return nil }
        return load(executable: executable)
    }()

    static func load(executable: URL) -> PackagedClientIdentity? {
        let bundleURL = executable.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let bundle = Bundle(url: bundleURL),
              let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let release = bundle.object(forInfoDictionaryKey: "RRGReleaseName") as? String,
              let capabilitiesVersion = bundle.object(forInfoDictionaryKey: "RRGCapabilitiesVersion") as? Int,
              let sourceRevision = bundle.object(forInfoDictionaryKey: "RRGSourceRevision") as? String,
              let expectedHash = bundle.object(forInfoDictionaryKey: "RRGExecutableSHA256") as? String,
              !release.isEmpty, capabilitiesVersion > 0,
              sourceRevision.count == 40, sourceRevision.allSatisfy(\.isHexDigit) else { return nil }
        guard let actualHash = hash(of: executable) else { return nil }
        guard actualHash.caseInsensitiveCompare(expectedHash) == .orderedSame else { return nil }
        return PackagedClientIdentity(release: release, version: "v" + shortVersion,
                                      capabilitiesVersion: capabilitiesVersion,
                                      sourceRevision: sourceRevision, executableSHA256: actualHash)
    }

    static func hash(of executable: URL) -> String? {
        guard let data = try? Data(contentsOf: executable) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
