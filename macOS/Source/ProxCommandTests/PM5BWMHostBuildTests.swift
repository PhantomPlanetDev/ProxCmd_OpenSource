import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct PM5BWMHostBuildTests {
    @Test func checkboxIsLimitedToPM5DevelopmentAndUsesHumanHelp() {
        for family in PhysicalDeviceFamily.allCases {
            #expect(PM5SourceSelection.showsBWMOption(family: family, channel: .development) == (family == .proxmark5))
            #expect(!PM5SourceSelection.showsBWMOption(family: family, channel: .stable))
        }
        #expect(!PM5SourceSelection.showsBWMOption(family: nil, channel: .development))
        #expect(PM5SourceSelection.bwmLabel == "Include BWM Support")
        #expect(PM5SourceSelection.bwmHelp == "Includes Battery/Wireless Module support in the PM5 firmware build. Enable this if your PM5 has the BWM installed.")
    }

    @Test func batteryEvidenceDefaultsOnWithoutResponsiveESPAndPreservesOverride() {
        let selection = PM5SourceSelection()
        let status = BWMStatus(fields: ["Battery SoC": "73 %", "Charge current": "0 mA", "Charge voltage": "4200 mV", "Charge enable": "disabled"])
        #expect(!status.responsive)
        #expect(!selection.includeBWM)
        selection.updateBWMDefault(isPM5: false, status: status)
        #expect(!selection.includeBWM)
        selection.updateBWMDefault(isPM5: true, status: BWMStatus())
        #expect(!selection.includeBWM)
        selection.updateBWMDefault(isPM5: true, status: status)
        #expect(selection.includeBWM)
        selection.setIncludeBWM(false)
        selection.updateBWMDefault(isPM5: true, status: status)
        #expect(!selection.includeBWM)
        selection.setIncludeBWM(true)
        selection.updateBWMDefault(isPM5: true, status: nil)
        #expect(selection.includeBWM)
    }

    @Test func choiceChangesBothPinnedAndLatestTargetsWithoutChangingSources() throws {
        let selection = PM5SourceSelection()
        selection.select(.development); selection.consentChecked = true; selection.approve()
        selection.version = .frostyLemon
        let regular = try #require(selection.target(latest: nil))
        selection.setIncludeBWM(true)
        let bwm = try #require(selection.target(latest: nil))
        try bwm.validate()
        #expect(bwm.source == regular.source)
        #expect(bwm.set.bwmHostBuild)
        #expect(bwm.set.storageIdentifier != regular.set.storageIdentifier)
        #expect(regular.set.storageIdentifier == "v4.23346")
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
            tag: "v4.23346", revision: String(repeating: "a", count: 40), platform: "PM5")
        let candidate = try PM5DevelopmentCandidate(source: source, description: "v4.23346-1-gaaaaaaa")
        selection.version = .latestDevelopment
        let latestBWM = try #require(selection.target(latest: candidate))
        #expect(latestBWM.set.bwmHostBuild)
        try latestBWM.validate()
        selection.setIncludeBWM(false)
        let latest = try #require(selection.target(latest: candidate))
        #expect(latest.source == latestBWM.source && latest.set.storageIdentifier != latestBWM.set.storageIdentifier)
        #expect(!latest.set.bwmHostBuild)
        #expect(!candidate.bwmHostBuild)
    }

    @Test func buildArgumentsActuallyChangeForFirmwareAndMatchingClient() {
        for enabled in [false, true] {
            let firmware = LocalPM5CompatibilityPreparer.buildArguments(cross: "/tmp/ARM-GNU/bin/arm-none-eabi-", bwm: enabled)
            let client = LocalPM5CompatibilityPreparer.clientBuildArguments(cross: "/tmp/ARM-GNU/bin/arm-none-eabi-", lz4Library: URL(fileURLWithPath: "/tmp/lz4"), bwm: enabled)
            for args in [firmware, client] {
                #expect(args.contains("PLATFORM=PM5"))
                #expect(args.contains(enabled ? "PLATFORM_EXTRAS=BWM" : "PLATFORM_EXTRAS="))
                #expect(!args.contains(enabled ? "PLATFORM_EXTRAS=" : "PLATFORM_EXTRAS=BWM"))
            }
        }
    }

    @Test func compiledSymbolsAreRequiredAndBoundToImageAndExactClientRevision() throws {
        let output = PM5MainBuildProvenance.requiredBWMSymbols.map { "08001000 T " + $0 }.joined(separator: "\n")
        let symbols = try PM5MainBuildProvenance.verifiedSymbols(in: output, bwm: true)
        #expect(symbols.count == 3)
        #expect(throws: FirmwarePreparationError.invalidFullimage) { try PM5MainBuildProvenance.verifiedSymbols(in: "00001000 T bwm_print_battery_status", bwm: true) }
        #expect(throws: FirmwarePreparationError.invalidFullimage) { try PM5MainBuildProvenance.verifiedSymbols(in: output.replacingOccurrences(of: " T ", with: " U "), bwm: true) }
        #expect(throws: FirmwarePreparationError.invalidFullimage) { try PM5MainBuildProvenance.verifiedSymbols(in: output, bwm: false) }
        #expect(try PM5MainBuildProvenance.verifiedSymbols(in: "00001000 T NormalFirmware", bwm: false).isEmpty)
        let target = FirmwareRestoreCatalog.frostyBWM.approved[0]
        let evidence = PM5MainBuildProvenance(repository: target.source.repository, sourceRevision: target.source.revision,
            matchingClientRevision: target.source.revision, target: "PM5", channel: "Development", bwmSupport: true,
            configuration: PM5MainBuildProvenance.configuration(bwm: true), fullimageSHA256: "verifiedhash",
            unstrippedSHA256: String(repeating: "a", count: 64), compiledCodeSHA256: String(repeating: "b", count: 64), verifiedSymbols: symbols)
        try evidence.verify(source: target.source, set: target.set, fullimageHash: "verifiedhash")
        #expect(throws: FirmwarePreparationError.invalidFullimage) { try evidence.verify(source: target.source, set: target.set, fullimageHash: "changed") }
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(evidence)) as? [String: Any])
        object["matchingClientRevision"] = String(repeating: "b", count: 40)
        let mismatch = try JSONDecoder().decode(PM5MainBuildProvenance.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(throws: FirmwarePreparationError.invalidFullimage) { try mismatch.verify(source: target.source, set: target.set, fullimageHash: "verifiedhash") }
    }

    @Test func mainAndESPPreparationStaySeparateAndSummaryShowsChoice() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let picker = try String(contentsOf: root.appending(path: "ProxCommand/UI/PM5FirmwareSourcePicker.swift"), encoding: .utf8)
        let main = try String(contentsOf: root.appending(path: "ProxCommand/UI/FirmwareView.swift"), encoding: .utf8)
        #expect(!picker.contains("PM5SourceSelection.bwmLabel"))
        #expect(main.contains("PM5SourceSelection.showsBWMOption") && main.contains(".toggleStyle(.checkbox)"))
        #expect(main.contains("PM5SourceSelection.bwmHelp") && main.contains("value(\"BWM Support\", sources.includeBWM"))
        #expect(!picker.contains("BWMArtifactAcquisition") && !picker.contains("prepareFirmware()"))
        let guide = try String(contentsOf: root.appending(path: "ProxCommand/UI/FirmwareGuideView.swift"), encoding: .utf8)
        #expect(guide.contains("update.target.set.bwmHostBuild"))
        let esp = try String(contentsOf: root.appending(path: "ProxCommand/BWM/BWMArtifactAcquisition.swift"), encoding: .utf8)
        #expect(!esp.contains("LocalPM5CompatibilityPreparer") && !esp.contains("FirmwareExecutor"))
    }

    @Test func strippedFirmwareMustRetainIdenticalCompiledCode() throws {
        let code = Data([1, 2, 3, 4])
        #expect(try PM5MainBuildProvenance.verifyCompiledCode(unstripped: code, fullimage: code).count == 64)
        #expect(throws: FirmwarePreparationError.invalidFullimage) {
            try PM5MainBuildProvenance.verifyCompiledCode(unstripped: code, fullimage: Data([1, 2, 3, 5]))
        }
        #expect(throws: FirmwarePreparationError.invalidFullimage) {
            try PM5MainBuildProvenance.verifyCompiledCode(unstripped: Data(), fullimage: Data())
        }
    }

    @Test func undecidedUpstreamMarkerRequiresVerifiedCleanSourceAndExactIdentity() throws {
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
            tag: "v4.23346", revision: String(repeating: "a", count: 40), platform: "PM5")
        let set = try PM5DevelopmentCandidate(source: source, description: "v4.23346-1-gaaaaaaa", bwmHostBuild: true).set
        let prefix = "Client: Iceman/HEAD/"
        let suffix = " 2026-10-01 22:15:53 615c10b21 compiler: Clang"
        let output = prefix + "v4.23346-1-gaaaaaaa-suspect" + suffix
        #expect(!LocalFirmwareClientVerifier.matches(output, set: set, sourceChecksum: "615c10b21"))
        #expect(LocalFirmwareClientVerifier.matches(output, set: set, sourceChecksum: "615c10b21", allowUndecided: true))
        for version in ["v4.23346-1-gaaaaaaa-dirty-suspect", "v4.23346-1-gaaaaaaa-unclean", "v4.23346-2-gbbbbbbb-suspect", "v4.23346-suspect"] {
            #expect(!LocalFirmwareClientVerifier.matches(prefix + version + suffix, set: set, sourceChecksum: "615c10b21", allowUndecided: true))
        }
        #expect(!LocalFirmwareClientVerifier.matches(output, set: set, sourceChecksum: "000000000", allowUndecided: true))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for file in ["FirmwareRuntime.swift", "FirmwareClientRuntime.swift"] {
            let builder = try String(contentsOf: root.appending(path: "ProxCommand/Firmware/" + file), encoding: .utf8)
            #expect(!builder.contains("common/default_version_pm3.c"))
            #expect(builder.contains("version-evidence.c"))
        }
    }

    @Test func prepareCurrentBWMHostAndMatchingClientWithoutHardware() async throws {
        guard FileManager.default.fileExists(atPath: "/tmp/ProxCmd-PM5-BWM-host-integration") else { return }
        let discovered = try await PM5DevelopmentDiscovery.applicationSupport.refresh()
        let candidate = try PM5DevelopmentCandidate(source: discovered.source, description: discovered.description, bwmHostBuild: true)
        let root = FileManager.default.temporaryDirectory.appending(path: "ProxCmd-PM5-BWM-host-" + UUID().uuidString)
        let acquirer = CachedRRGSourceAcquirer.applicationSupport
        let builder = LocalPM5CompatibilityPreparer()
        let clientSource = try await acquirer.acquire(candidate.source, into: root.appending(path: "client-source"))
        let clientDirectory = root.appending(path: "matching-client")
        let clientManifest = try await builder.prepareClient(source: clientSource, set: candidate.set, into: clientDirectory)
        let client = try PreparedFirmwareClientStore.applicationSupport.install(staged: clientDirectory, manifest: clientManifest, set: candidate.set)
        let firmwareSource = try await acquirer.acquire(candidate.source, into: root.appending(path: "firmware-source"))
        let staging = root.appending(path: "firmware")
        let manifest = try await builder.prepareFirmware(source: firmwareSource, set: candidate.set, client: client, into: staging)
        let evidence = try #require(manifest.mainBuild)
        #expect(evidence.verifiedSymbols.count == 3 && evidence.bwmSupport)
        #expect(evidence.sourceRevision == client.manifest.source.revision)
        let runtime = try FirmwareRuntimeStore.applicationSupport.install(staged: staging, manifest: manifest, set: candidate.set)
        try LocalFirmwareClientVerifier().verify(runtime, set: candidate.set)
        let result = ["runtime": runtime.directory.path, "revision": candidate.fullCommit, "description": candidate.description,
                      "client": client.executable.path, "workspace": root.path]
        try JSONEncoder().encode(result).write(to: URL(fileURLWithPath: "/tmp/ProxCmd-PM5-BWM-host-result.json"))
        print("PM5 BWM HOST PREPARED " + runtime.directory.path)
    }
}
