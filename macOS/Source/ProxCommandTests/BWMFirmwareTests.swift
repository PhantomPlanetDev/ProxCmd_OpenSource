import CryptoKit
import Foundation
import Testing
@testable import ProxCommand

struct BWMFirmwareTests {
    @Test func validatesApplicationDescriptorSegmentsChecksumAndHash() throws {
        let data = BWMTestFixtures.image()
        let image = try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename)
        #expect(image.version == "v1.0.0-14-g4818511")
        #expect(image.sha256 == BWMFirmwareImage.hash(data))
        var hashed = data; hashed[23] = 1
        hashed.append(Data(SHA256.hash(data: hashed)))
        #expect(try BWMFirmwareImage.validate(hashed, filename: BWMFirmwareImage.filename).size == 336)
        hashed[hashed.count - 1] ^= 1
        #expect(throws: BWMError.self) { try BWMFirmwareImage.validate(hashed, filename: BWMFirmwareImage.filename) }
    }

    @Test(arguments: ["proxmark5_bwm_allinone.bin", "bootloader.bin", "partition-table.bin", "unknown.bin"])
    func refusesNonApplicationPayloads(_ name: String) {
        #expect(throws: BWMError.self) { try BWMFirmwareImage.validate(BWMTestFixtures.image(), filename: name) }
    }

    @Test(arguments: [0, 12, 32, 48, 80, 303]) func rejectsCorruptedHeaderDescriptorOrPayload(_ offset: Int) {
        var data = BWMTestFixtures.image(); data[offset] ^= 1
        #expect(throws: BWMError.self) { try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename) }
    }

    @Test func rejectsTruncatedOversizedAndMergedImages() {
        for data in [Data(), BWMTestFixtures.image().prefix(280), Data(repeating: 0, count: BWMFirmwareImage.maximumSize + 1), Data(repeating: 0, count: 4096) + BWMTestFixtures.image()] {
            #expect(throws: BWMError.self) { try BWMFirmwareImage.validate(data, filename: BWMFirmwareImage.filename) }
        }
    }

    @Test func selectsOnlyOneAppImageFromOfficialArchive() throws {
        #expect(try BWMOfficialBuild.selectImage(["bootloader.bin", "partition-table.bin", "proxmark5_bwm_allinone.bin", BWMFirmwareImage.filename]) == BWMFirmwareImage.filename)
        #expect(throws: BWMError.self) { try BWMOfficialBuild.selectImage([BWMFirmwareImage.filename, "other/" + BWMFirmwareImage.filename]) }
        #expect(throws: BWMError.self) { try BWMOfficialBuild.selectImage(["../" + BWMFirmwareImage.filename]) }
        #expect(throws: BWMError.self) { try BWMOfficialBuild.selectImage(["proxmark5_bwm_allinone.bin"]) }
    }

    @Test func publicReleaseOrPinnedMasterNeverUsesActions() throws {
        let revision = String(repeating: "a", count: 40)
        let source = try BWMSourcePlan.resolve(releases: Data("[]".utf8), revision: revision)
        #expect(source.revision == revision && source.assetURL == nil && source.tag == nil)
        #expect(throws: BWMError.self) { try BWMSourcePlan.resolve(releases: Data("[]".utf8), revision: "master") }
        let release = Data("""
        [{"draft":false,"prerelease":false,"tag_name":"v1.2.3","assets":[{"name":"proxmark5_bwm.zip","digest":"sha256:\(String(repeating: "b", count: 64))","browser_download_url":"https://github.com/RfidResearchGroup/Proxmark5_BWM_esp32/releases/download/v1.2.3/proxmark5_bwm.zip"}]}]
        """.utf8)
        #expect(throws: BWMError.self) { try BWMSourcePlan.resolve(releases: release, revision: revision) }
        let plan = try BWMSourcePlan.resolve(releases: release, revision: revision, tag: "v1.2.3")
        #expect(plan.assetURL?.host == "github.com" && plan.tag == "v1.2.3")
        try BWMBuildTools.validateVersion("ESP-IDF v5.5.2\n")
        for version in ["ESP-IDF v5.5.1", "ESP-IDF v5.5.2-dirty", "ESP-IDF v5.5.20", "unknown"] {
            #expect(throws: BWMError.self) { try BWMBuildTools.validateVersion(version) }
        }
    }

    @Test @MainActor func sourceProvenanceAndRegularFileAreRequired() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = BWMTestFixtures.image()
        var provenance = try BWMTestFixtures.provenance(data)
        provenance.origin = .sourceBuild
        provenance.espIDFVersion = BWMBuildTools.version
        provenance.espIDFRevision = BWMBuildTools.revision
        provenance.target = "esp32c2"
        let source = BWMArtifactProvenance(repository: provenance.repository, workflow: "", runID: 0, artifactID: 0,
            artifactName: BWMFirmwareImage.filename, branch: "master", revision: provenance.revision,
            downloadedAt: .now, artifactDigest: "sha256:" + provenance.image.sha256, image: provenance.image,
            origin: .sourceBuild, espIDFVersion: BWMBuildTools.version, espIDFRevision: BWMBuildTools.revision, target: "esp32c2")
        let store = BWMFirmwareStore(root: root)
        let package = try store.save(data, provenance: source)
        #expect(store.load() == package)
        #expect(try BWMFirmwareImage.read(package.imageURL) == data)
        let link = root.appending(path: BWMFirmwareImage.filename)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: package.imageURL)
        #expect(throws: BWMError.self) { try BWMFirmwareImage.read(link) }
        var wrong = source; wrong.target = "esp32c3"
        #expect(throws: BWMError.self) { try wrong.validate() }
        wrong = source; wrong.espIDFVersion = "5.4"
        #expect(throws: BWMError.self) { try wrong.validate() }
    }

    @Test @MainActor func packagePersistsVerifiesAndRefusesDeletionWhileReserved() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BWMFirmwareStore(root: root)
        let data = BWMTestFixtures.image()
        let package = try store.save(data, provenance: BWMTestFixtures.provenance(data))
        #expect(store.load() == package)
        #expect(throws: BWMError.self) { try store.delete(package, reserved: true) }
        #expect(store.load() != nil)
        try store.delete(package, reserved: false)
        #expect(store.load() == nil)
    }

    @Test func gatesBatteryIdentityModuleAndImage() throws {
        let valid = BWMOutputParser.status(try BWMTestFixtures.status())
        #expect(BWMUpdateState.gate(pm5: true, uid: "PM5", status: valid, idle: true, validImage: true) == nil)
        for status in [BWMStatus(), BWMOutputParser.status("BWM link baud....... 460800 bps"),
                       BWMOutputParser.status(try BWMTestFixtures.status().replacingOccurrences(of: "74 %", with: "49 %")),
                       BWMOutputParser.status(try BWMTestFixtures.status().replacingOccurrences(of: "Battery SoC", with: "Unavailable"))] {
            #expect(BWMUpdateState.gate(pm5: true, uid: "PM5", status: status, idle: true, validImage: true) != nil)
        }
        #expect(BWMUpdateState.gate(pm5: false, uid: "PM5", status: valid, idle: true, validImage: true) != nil)
        #expect(BWMUpdateState.gate(pm5: true, uid: nil, status: valid, idle: true, validImage: true) != nil)
        #expect(BWMUpdateState.gate(pm5: true, uid: "PM5", status: valid, idle: false, validImage: true) != nil)
        #expect(BWMUpdateState.gate(pm5: true, uid: "PM5", status: valid, idle: true, validImage: false) != nil)
    }

    @Test func otaRequiresConfirmationAcknowledgementReconnectAndSameDeviceVersion() throws {
        var state = BWMUpdateState()
        #expect(throws: BWMError.self) { try state.begin(uid: "a", hash: "b") }
        state.prepare(uid: "a", hash: "b")
        #expect(throws: BWMError.self) { try state.begin(uid: "other", hash: "b") }
        #expect(throws: BWMError.self) { try state.begin(uid: "a", hash: "changed") }
        try state.begin(uid: "a", hash: "b")
        state.observe("[+] BWM firmware uploaded; resetting the PM5 to re-sync the link...")
        #expect(state.phase == .rebooting)
        state.awaitReconnect()
        #expect(state.phase == .reconnecting)
        #expect(throws: BWMError.self) { try state.verify(uid: "other", runningVersion: "v1", expectedVersion: "v1") }
        #expect(throws: BWMError.self) { try state.verify(uid: "a", runningVersion: "old", expectedVersion: "v1") }
        try state.verify(uid: "a", runningVersion: "v1", expectedVersion: "v1")
        #expect(state.phase == .success)
    }

    @Test func missingUploadAcknowledgementNeverSucceedsAndReadyCanCancel() throws {
        var state = BWMUpdateState()
        state.prepare(uid: "a", hash: "b"); state.cancel()
        #expect(state.phase == .cancelled)
        state.prepare(uid: "a", hash: "b"); try state.begin(uid: "a", hash: "b")
        state.awaitReconnect()
        #expect(state.phase == .failure)
        #expect(throws: BWMError.self) { try state.verify(uid: "a", runningVersion: "v1", expectedVersion: "v1") }
    }

    @Test @MainActor func bwmBuildVariantKeepsPinnedSourceAndSeparatePackageOwnership() throws {
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
            tag: "v4.23346", revision: "e6d7cd1f9d330b930073f32cda06e308774cd36d", platform: "PM5")
        let plain = try PM5DevelopmentCandidate(source: source, description: "v4.23346-10-ge6d7cd1f9")
        let bwm = try PM5DevelopmentCandidate(source: source, description: plain.description, bwmHostBuild: true)
        #expect(plain.set.identifier != bwm.set.identifier)
        #expect(bwm.source == plain.source && bwm.set.requiredClientVersion == plain.set.requiredClientVersion)
        #expect(bwm.set.bwmHostBuild && !plain.set.bwmHostBuild)
        #expect(LocalPM5CompatibilityPreparer.buildArguments(cross: "arm-", bwm: true).contains("PLATFORM_EXTRAS=BWM"))
        #expect(LocalPM5CompatibilityPreparer.buildArguments(cross: "arm-", bwm: true).contains("PLATFORM=PM5"))
        #expect(!LocalPM5CompatibilityPreparer.buildArguments(cross: "arm-").contains("PLATFORM_EXTRAS=BWM"))
    }
}
