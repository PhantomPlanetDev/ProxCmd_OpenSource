import Foundation

struct ApprovedPM5Firmware: Equatable {
    let set: FirmwareCompatibilitySet
    let source: FirmwareSourceIdentity

    var identifier: String { self.set.identifier }
    var displayName: String { self.set.release.version.description + " — " + self.set.release.nickname }

    func validate() throws {
        guard set.requiredClientVersion == set.release.version,
              set.requiredDeviceFirmwareVersion == set.release.version else {
            throw FirmwarePreparationError.unsupportedSource
        }
        try source.validate(against: set, approvedSources: [source])
    }
}

struct RRGRelease: Decodable, Equatable {
    let tagName: String
    let name: String
    let publishedAt: String?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case publishedAt = "published_at"
    }
}

protocol RRGReleaseListing {
    func releases() async throws -> [RRGRelease]
    func revision(for tag: String) async throws -> String
    func supportsPM5(revision: String) async throws -> Bool
}

struct GitHubRRGReleaseListing: RRGReleaseListing {
    private let repository = "https://api.github.com/repos/RfidResearchGroup/proxmark3"

    func releases() async throws -> [RRGRelease] {
        var all: [RRGRelease] = []
        for page in 1...10 {
            let batch = try JSONDecoder().decode([RRGRelease].self, from: await data(at: repository + "/releases?per_page=100&page=" + String(page)))
            all.append(contentsOf: batch)
            if batch.count < 100 { return all }
        }
        throw FirmwarePreparationError.sourceUnavailable
    }

    func revision(for tag: String) async throws -> String {
        guard tag.range(of: #"^v[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            throw FirmwarePreparationError.unsupportedSource
        }
        struct Commit: Decodable { let sha: String }
        return try JSONDecoder().decode(Commit.self, from: await data(at: repository + "/commits/" + tag)).sha
    }

    func supportsPM5(revision: String) async throws -> Bool {
        guard revision.count == 40, revision.allSatisfy(\.isHexDigit) else { return false }
        let root = "https://raw.githubusercontent.com/RfidResearchGroup/proxmark3/" + revision
        let sample = String(decoding: try await data(at: root + "/Makefile.platform.sample"), as: UTF8.self)
        let hardware = String(decoding: try await data(at: root + "/common_arm/Makefile.hal"), as: UTF8.self)
        return PM5SourceEvidence.isSupported(sample: sample, hardware: hardware)
    }

    private func data(at address: String) async throws -> Data {
        guard let url = URL(string: address) else { throw FirmwarePreparationError.sourceUnavailable }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ProxCommand", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw FirmwarePreparationError.sourceUnavailable
        }
        return data
    }
}

struct FirmwareRestoreDiscovery: Equatable {
    let officialReleases: [RRGRelease]
    let verifiedPM5: [ApprovedPM5Firmware]
    let latestUpstream: IcemanReleaseVersion?
}

struct FirmwareRestoreCatalog: Equatable {
    let approved: [ApprovedPM5Firmware]

    static let production = Self(approved: [ApprovedPM5Firmware(set: FirmwareCatalog.local.historicalRestoreBaseline, source: .supported)])

    static var frostyBWM: Self {
        let base = FirmwareCatalog.local.historicalRestoreBaseline
        var set = FirmwareCompatibilitySet(identifier: FirmwareSourceIdentity.supportedBWMIdentifier, release: base.release,
            requiredClientVersion: base.requiredClientVersion, requiredDeviceFirmwareVersion: base.requiredDeviceFirmwareVersion,
            package: nil)
        set.bwmHostBuild = true
        return Self(approved: [ApprovedPM5Firmware(set: set, source: .supported)])
    }

    var approvedSources: [FirmwareSourceIdentity] { approved.map(\.source) }

    func contains(_ candidate: ApprovedPM5Firmware) -> Bool {
        approved.contains(candidate) &&
        approved.filter { $0.set.release.version == candidate.set.release.version }.count == 1 &&
        (try? candidate.validate()) != nil
    }

    func refresh(using listing: any RRGReleaseListing) async throws -> FirmwareRestoreDiscovery {
        let releases = try await listing.releases().filter { $0.tagName.hasPrefix("v") }
        var verified: [ApprovedPM5Firmware] = []
        for candidate in approved where contains(candidate) && releases.contains(where: { $0.tagName == candidate.source.tag }) {
            let revision = try await listing.revision(for: candidate.source.tag)
            guard revision == candidate.source.revision,
                  try await listing.supportsPM5(revision: revision) else { continue }
            verified.append(candidate)
        }
        let latest = releases.compactMap { IcemanReleaseVersion.normalize($0.tagName) }.max { left, right in
            left.major == right.major ? left.release < right.release : left.major < right.major
        }
        return FirmwareRestoreDiscovery(officialReleases: releases, verifiedPM5: verified, latestUpstream: latest)
    }
}
