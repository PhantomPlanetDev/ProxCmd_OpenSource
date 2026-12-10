import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct PM5SourceSelectionTests {
    @Test func stableDefaultsToNoTargetAndConsentIsExplicit() throws {
        let model = PM5SourceSelection()
        #expect(PM5ReleaseChannel.allCases == [.stable, .development])
        #expect(model.channel == .stable)
        #expect(model.target(latest: nil) == nil)
        let stable = DeviceFirmwareComponents.statuses(profile: nil, target: nil, downloaded: true, clientReady: true, canOperate: true)
        #expect(stable.allSatisfy { !$0.canDownload && !$0.canInstall })
        #expect(PM5SourceVersion.allCases == [.latestDevelopment, .frostyLemon])
        model.select(.development)
        #expect(model.consentPending)
        #expect(model.channel == .stable)
        model.approve()
        #expect(!model.approvedDevelopment)
        model.consentChecked = true
        model.cancel()
        #expect(model.target(latest: nil) == nil)
        #expect(!model.consentPending)
        model.select(.development)
        model.consentChecked = true
        model.approve()
        #expect(model.channel == .development)
        #expect(model.version == .latestDevelopment)
        #expect(model.target(latest: nil) == nil)
        model.version = .frostyLemon
        let target = try #require(model.target(latest: nil))
        #expect(target.source == .supported)
        #expect(!target.set.bwmHostBuild)
        try target.validate()
        let workflow = FirmwareUpdateWorkflow()
        #expect(workflow.phase == .idle)
    }

    @Test func sourceSwitchingPreservesIndependentPinnedTargetsAndNeverPromotesStable() throws {
        let model = PM5SourceSelection()
        model.select(.development); model.consentChecked = true; model.approve()
        model.version = .frostyLemon
        let frosty = try #require(model.target(latest: nil))
        model.version = .latestDevelopment
        #expect(model.target(latest: nil) == nil)
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
            tag: "v4.23346", revision: String(repeating: "a", count: 40), platform: "PM5")
        let candidate = try PM5DevelopmentCandidate(source: source, description: "v4.23346-1-gaaaaaaa")
        let latest = try #require(model.target(latest: candidate))
        #expect(latest.source == source)
        #expect(latest.set.identifier != frosty.set.identifier)
        #expect(throws: FirmwarePreparationError.self) { try frosty.source.validate(against: latest.set) }
        let bwm = try PM5DevelopmentCandidate(source: source, description: candidate.description, bwmHostBuild: true)
        #expect(bwm.set.identifier != latest.set.identifier)
        model.version = .frostyLemon
        #expect(model.target(latest: bwm) == frosty)
        model.select(.stable)
        #expect(model.target(latest: bwm) == nil)
        model.select(.development)
        #expect(!model.consentPending)
        #expect(model.target(latest: bwm) == frosty)
    }

    @Test func sourceMetadataReportsOnlyExplicitCapabilityAndBWMDefinitions() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(PM5SourceBuildMetadata.read(at: root).capabilitiesVersion == nil)
        #expect(!PM5SourceBuildMetadata.read(at: root).supportsBWM)
        try FileManager.default.createDirectory(at: root.appending(path: "include"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "common_arm"), withIntermediateDirectories: true)
        try Data("#define CAPABILITIES_VERSION 13\n".utf8).write(to: root.appending(path: "include/pm3_cmd.h"))
        try Data("ifneq (,$(findstring BWM,$(PLATFORM_EXTRAS_TMP)))\nPLATFORM_DEFS += -DWITH_BWM_FORWARD -DWITH_BWM_STATUS\n".utf8)
            .write(to: root.appending(path: "common_arm/Makefile.hal"))
        #expect(PM5SourceBuildMetadata.read(at: root).capabilitiesVersion == 13)
        #expect(PM5SourceBuildMetadata.read(at: root).supportsBWM)
    }
}
