import Foundation

struct DeviceInstalledVersions: Codable, Equatable {
    let operatingSystem: String?
    let proxmark: String?
    let hmi: String?

    static func iCopyXFlash(os: String, pm: String, hmi: String) -> Self {
        Self(operatingSystem: os, proxmark: pm, hmi: hmi)
    }
}

enum DevicePackageStatus: String, Codable {
    case unavailable
    case prepared
    case verified
}

struct DevicePreparedPackage: Codable, Equatable {
    let owner: PhysicalDeviceFamily
    let track: DeviceFirmwareTrack
    let releaseVersion: String
    let sourceRevision: String?
    let clientSHA256: String?
    let resourceSHA256: String?
    let preparedAt: Date
    let status: DevicePackageStatus

    func belongs(to profile: DeviceOperationProfile) -> Bool {
        owner == profile.family && track == profile.firmwareTrack
    }
}

struct DevicePackageInventory: Codable, Equatable {
    private(set) var packages: [PhysicalDeviceFamily: DevicePreparedPackage] = [:]
    private(set) var installed: [PhysicalDeviceFamily: DeviceInstalledVersions] = [:]

    func package(for profile: DeviceOperationProfile) -> DevicePreparedPackage? {
        guard let package = packages[profile.family], package.belongs(to: profile) else { return nil }
        return package
    }

    func installedVersions(for profile: DeviceOperationProfile) -> DeviceInstalledVersions? {
        installed[profile.family]
    }

    mutating func record(_ package: DevicePreparedPackage) {
        packages[package.owner] = package
    }

    mutating func recordInstalled(_ versions: DeviceInstalledVersions, for family: PhysicalDeviceFamily) {
        installed[family] = versions
    }
}

struct DevicePackageStore {
    let url: URL

    func load() throws -> DevicePackageInventory {
        guard FileManager.default.fileExists(atPath: url.path) else { return DevicePackageInventory() }
        return try JSONDecoder().decode(DevicePackageInventory.self, from: Data(contentsOf: url))
    }

    func save(_ inventory: DevicePackageInventory) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(inventory)
        try data.write(to: url, options: .atomic)
    }
}
