import Foundation
import Observation

enum PM5ReleaseChannel: String, CaseIterable, Identifiable {
    case stable = "Stable"
    case development = "Development"
    var id: String { rawValue }
}

enum PM5SourceVersion: String, CaseIterable, Identifiable {
    case latestDevelopment = "Latest Development"
    case frostyLemon = "Frosty Lemon · v4.23346 (historical source)"
    var id: String { rawValue }
}

@MainActor
@Observable
final class PM5SourceSelection {
    private(set) var channel = PM5ReleaseChannel.stable
    var version = PM5SourceVersion.latestDevelopment
    private(set) var approvedDevelopment = false
    private(set) var consentPending = false
    var consentChecked = false
    private var detectedBWM = false
    private var bwmOverride: Bool?
    var includeBWM: Bool { bwmOverride ?? detectedBWM }
    static let bwmLabel = "Include BWM Support"
    static let bwmHelp = "Includes Battery/Wireless Module support in the PM5 firmware build. Enable this if your PM5 has the BWM installed."

    static func showsBWMOption(family: PhysicalDeviceFamily?, channel: PM5ReleaseChannel) -> Bool {
        family == .proxmark5 && channel == .development
    }

    func updateBWMDefault(isPM5: Bool, status: BWMStatus?) {
        detectedBWM = isPM5 && (status.map { $0.supportsCharging || $0.chargePercent.map { (0...100).contains($0) } == true } ?? false)
    }

    func setIncludeBWM(_ value: Bool) { bwmOverride = value }

    func select(_ channel: PM5ReleaseChannel) {
        if channel == .development && !approvedDevelopment {
            consentChecked = false
            consentPending = true
        } else { self.channel = channel }
    }

    func approve() {
        guard consentPending, consentChecked else { return }
        approvedDevelopment = true
        consentPending = false
        channel = .development
    }

    func cancel() { consentPending = false; consentChecked = false }

    func target(latest: PM5DevelopmentCandidate?) -> FirmwareInstallTarget? {
        guard channel == .development, approvedDevelopment else { return nil }
        switch version {
        case .frostyLemon:
            guard let candidate = FirmwareRestoreCatalog.production.approved.first(where: { $0.source == .supported }) else { return nil }
            if includeBWM { return .restore(FirmwareRestoreCatalog.frostyBWM.approved[0], .frostyBWM) }
            return .restore(candidate, .production)
        case .latestDevelopment:
            guard let latest, let candidate = try? PM5DevelopmentCandidate(source: latest.source,
                description: latest.description, bwmHostBuild: includeBWM) else { return nil }
            return .development(candidate)
        }
    }
}

nonisolated struct PM5SourceBuildMetadata {
    let capabilitiesVersion: Int?
    let supportsBWM: Bool

    static func read(at directory: URL) -> Self {
        let header = (try? String(contentsOf: directory.appending(path: "include/pm3_cmd.h"), encoding: .utf8)) ?? ""
        let hardware = (try? String(contentsOf: directory.appending(path: "common_arm/Makefile.hal"), encoding: .utf8)) ?? ""
        let version = header.split(separator: "\n").compactMap { line -> Int? in
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 3, parts[0] == "#define", parts[1] == "CAPABILITIES_VERSION" else { return nil }
            return Int(parts[2])
        }
        return Self(capabilitiesVersion: version.count == 1 ? version.first : nil,
                    supportsBWM: hardware.contains("findstring BWM,$(PLATFORM_EXTRAS_TMP)") &&
                        hardware.contains("-DWITH_BWM_FORWARD") && hardware.contains("-DWITH_BWM_STATUS"))
    }
}
