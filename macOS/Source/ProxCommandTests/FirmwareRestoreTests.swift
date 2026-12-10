import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwareRestoreTests {
    private let latest = FirmwareCatalog.local.latestSupported

    @Test func refreshOffersOnlyPinnedRevisionsWithPM5Evidence() async throws {
        let older = candidate(version: 21611, revision: String(repeating: "a", count: 40))
        let catalog = FirmwareRestoreCatalog(approved: [ApprovedPM5Firmware(set: latest, source: .supported), older])
        let listing = FixtureListing(
            releases: [release("v4.99999"), release("v4.23346"), release("v4.21611")],
            revisions: ["v4.23346": FirmwareSourceIdentity.supported.revision, "v4.21611": older.source.revision],
            supported: [FirmwareSourceIdentity.supported.revision]
        )
        let discovery = try await catalog.refresh(using: listing)
        #expect(discovery.latestUpstream?.description == "v4.99999")
        #expect(discovery.verifiedPM5.map(\.identifier) == [latest.identifier])
        #expect(!discovery.verifiedPM5.contains(older))
        #expect(catalog.contains(older))
        #expect(FirmwareCatalog.local.latestSupported == latest)
    }

    @Test func changedOfficialRevisionIsNotAvailable() async throws {
        let catalog = FirmwareRestoreCatalog.production
        let listing = FixtureListing(releases: [release("v4.23346")], revisions: ["v4.23346": String(repeating: "b", count: 40)], supported: [String(repeating: "b", count: 40)])
        #expect(try await catalog.refresh(using: listing).verifiedPM5.isEmpty)
    }

    @Test func restoreModelRefreshKeepsSelectionAndLatestSupportedSeparate() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = FirmwareRestoreCatalog.production
        let model = FirmwareRestoreModel(
            catalog: catalog,
            store: FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: catalog.approvedSources),
            listing: FixtureListing(releases: [release("v4.99999"), release("v4.23346"), release("v4.21611")], revisions: ["v4.23346": FirmwareSourceIdentity.supported.revision], supported: [FirmwareSourceIdentity.supported.revision])
        )
        model.reload(installedVersion: "v4.21611-1714-gf76ae2b3f-suspect")
        #expect(model.options.contains(where: { $0.state == .installed && $0.candidate == nil }))
        #expect(model.selectedOption?.state == .available)
        let selected = model.selectedIdentifier
        await model.refresh(installedVersion: "v4.21611-1714-gf76ae2b3f-suspect")
        #expect(model.selectedIdentifier == selected)
        #expect(model.discovery?.latestUpstream?.description == "v4.99999")
        #expect(model.selectedCandidate?.set == latest)
        #expect(FirmwareCatalog.local.latestSupported == latest)
    }

    @Test func sourceEvidenceRejectsHistoricalTagWithoutPM5Platform() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let sample = root.appending(path: "Makefile.platform.sample")
        let hardware = root.appending(path: "common_arm/Makefile.hal")
        try FileManager.default.createDirectory(at: hardware.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("PLATFORM=PM3RDV4\n#PLATFORM=PM5".utf8).write(to: sample)
        try Data("else ifeq ($(PLATFORM),PM5)\nPLATFORM_DEFS = -DPM5 -DCHIP_AT32F435_37".utf8).write(to: hardware)
        try PM5SourceEvidence.verify(in: root)
        try Data("PLATFORM=PM3RDV4".utf8).write(to: sample)
        #expect(throws: FirmwarePreparationError.unsupportedSource) { try PM5SourceEvidence.verify(in: root) }
    }

    @Test func installedDownloadedAvailableAndMultipleLocalVersionsStayDistinct() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let older = candidate(version: 22000, revision: String(repeating: "a", count: 40))
        let catalog = FirmwareRestoreCatalog(approved: [ApprovedPM5Firmware(set: latest, source: .supported), older])
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: catalog.approvedSources)
        let library = FirmwareRestoreLibrary(catalog: catalog, store: store)
        var options = try library.options(installedVersion: "v4.21611-1714-gf76ae2b3f-suspect", discovery: nil)
        #expect(options.last?.state == .installed)
        #expect(options.last?.candidate == nil)
        #expect(options.filter { $0.state == .available }.count == 2)
        _ = try install(candidate: older, store: store, in: root.appending(path: "older"))
        _ = try install(candidate: ApprovedPM5Firmware(set: latest, source: .supported), store: store, in: root.appending(path: "target"))
        options = try library.options(installedVersion: "v4.21611-1714-gf76ae2b3f-suspect", discovery: nil)
        #expect(options.filter { $0.state == .downloaded }.count == 2)
        #expect(try store.retained(set: older.set) != nil)
        #expect(try store.retained(set: latest) != nil)
        options = try library.options(installedVersion: latest.release.version.description, discovery: nil)
        #expect(options.first?.state == .installed)
        #expect(options.first?.isDownloaded == true)
        #expect(options.contains(where: { $0.candidate == older && $0.state == .downloaded }))
    }

    @Test func confirmedDeletionChangesDownloadedToAvailableAndInstallToDownload() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = FirmwareRestoreCatalog.production
        let store = FirmwareRuntimeStore(root: root.appending(path: "Device Runtimes/Proxmark5"), approvedSources: catalog.approvedSources)
        _ = try install(candidate: ApprovedPM5Firmware(set: latest, source: .supported), store: store, in: root.appending(path: "staged"))
        let library = FirmwareRestoreLibrary(catalog: catalog, store: store)
        #expect(try library.options(installedVersion: "v4.21611", discovery: nil).first { $0.candidate?.set == latest }?.state == .downloaded)
        #expect(FirmwareOverview(installedRaw: "v4.21611", supported: latest.release, downloaded: true).primaryAction == .install)
        #expect(try store.delete(set: latest, confirmed: true, isInUse: false))
        #expect(try library.options(installedVersion: "v4.21611", discovery: nil).first { $0.candidate?.set == latest }?.state == .available)
        #expect(FirmwareOverview(installedRaw: "v4.21611", supported: latest.release, downloaded: false).primaryAction == .download)
        #expect(try store.retained(set: latest) == nil)
    }

    @Test func cancellationAndActiveRuntimeLeaveDownloadIntact() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FirmwareRuntimeStore(root: root.appending(path: "Device Runtimes/Proxmark5"))
        let runtime = try install(candidate: ApprovedPM5Firmware(set: latest, source: .supported), store: store, in: root.appending(path: "staged"))
        #expect(try !store.delete(set: latest, confirmed: false, isInUse: false))
        #expect(throws: FirmwarePreparationError.runtimeInUse) { try store.delete(set: latest, confirmed: true, isInUse: true) }
        #expect(FileManager.default.fileExists(atPath: runtime.clientURL.path))
        #expect(try store.retained(set: latest) != nil)
    }

    @Test func deletingOneVersionPreservesOtherVersionsAndUnrelatedFiles() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let older = candidate(version: 22000, revision: String(repeating: "a", count: 40))
        let catalog = FirmwareRestoreCatalog(approved: [ApprovedPM5Firmware(set: latest, source: .supported), older])
        let store = FirmwareRuntimeStore(root: root.appending(path: "Device Runtimes/Proxmark5"), approvedSources: catalog.approvedSources)
        _ = try install(candidate: older, store: store, in: root.appending(path: "older"))
        _ = try install(candidate: ApprovedPM5Firmware(set: latest, source: .supported), store: store, in: root.appending(path: "latest"))
        let unrelated = root.appending(path: "Library/card.json")
        try FileManager.default.createDirectory(at: unrelated.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("saved card".utf8).write(to: unrelated)
        #expect(try store.delete(set: latest, confirmed: true, isInUse: false))
        #expect(try store.retained(set: older.set) != nil)
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(try store.retained(set: latest) == nil)
    }

    @Test func availablePreparationBuildsOnlySelectedVersionAndPreservesExistingRuntimeOnFailure() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let older = candidate(version: 22000, revision: String(repeating: "a", count: 40))
        let catalog = FirmwareRestoreCatalog(approved: [ApprovedPM5Firmware(set: latest, source: .supported), older])
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: catalog.approvedSources)
        let source = FixtureAcquirer()
        let preparer = FixturePreparer()
        let service = FirmwarePreparationService(acquirer: source, preparer: preparer, store: store, clientVerifier: FixtureVerifier(approvedSources: catalog.approvedSources))
        let active = try await service.prepare(set: older.set, source: older.source, workspace: root.appending(path: "work"))
        try active.verify(set: older.set)
        #expect(source.acquired == [older.source])
        #expect(preparer.prepared == [older.set])
        #expect(try store.retained(set: latest) == nil)
        let reused = try await service.prepare(set: older.set, source: older.source, workspace: root.appending(path: "unused"))
        #expect(reused.runtime.directory == active.runtime.directory)
        #expect(source.acquired.count == 1)
        let failing = FirmwarePreparationService(acquirer: source, preparer: FixturePreparer(fail: true), store: store, clientVerifier: FixtureVerifier(approvedSources: catalog.approvedSources))
        do {
            _ = try await failing.prepare(set: latest, source: .supported, workspace: root.appending(path: "failed"))
            Issue.record("Preparation unexpectedly succeeded")
        } catch {
            #expect(error as? FirmwarePreparationError == .buildFailed)
        }
        #expect(try store.active(set: older.set)?.manifest.source == older.source)
        #expect(try store.retained(set: older.set) != nil)
        #expect(try store.retained(set: latest) == nil)
    }

    @Test func sourceSubstitutionAndUnapprovedHistoricalVersionFailClosed() throws {
        let older = candidate(version: 22000, revision: String(repeating: "a", count: 40))
        let wrong = FirmwareSourceIdentity(repository: "https://github.com/other/proxmark3", tag: older.source.tag, revision: older.source.revision, platform: "PM5")
        #expect(throws: FirmwarePreparationError.unsupportedSource) { try wrong.validate(against: older.set, approvedSources: [wrong]) }
        #expect(!FirmwareRestoreCatalog.production.contains(older))
    }

    @Test func restoreGateKeepsPM5USBClientAndFullimageRestrictions() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let older = candidate(version: 22000, revision: String(repeating: "a", count: 40))
        let catalog = FirmwareRestoreCatalog(approved: [older])
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: catalog.approvedSources)
        let installed = try install(candidate: older, store: store, in: root.appending(path: "staged"))
        let verifier = FixtureVerifier(approvedSources: catalog.approvedSources)
        let active = try FirmwareRuntimeActivator(store: store, verifier: verifier).activate(installed, set: older.set)
        let usb = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000, vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101", "/dev/tty.usbmodem2101"])
        let bootloader = VerifiedBootloader(original: usb, current: usb, endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101"), diagnostic: "Device is running the bootloader.")
        let good = FirmwareUpdateGate(target: .restore(older, catalog), activeRuntime: active, profile: profile(), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true)
        try good.validate()
        try FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(client: "v4.22000", firmware: "v4.22000"), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true).validate()
        let command = try FirmwareExecutor(runner: NoProcessRunner(), clientVerifier: verifier,
                                           payloadVerifier: HostFixturePayloadVerifier()).invocation(for: good)
        #expect(command.executable == installed.clientURL)
        #expect(command.arguments == ["/dev/cu.usbmodem2101", "--flash", "--image", installed.fullimageURL.path])
        #expect(!command.arguments.contains("--force"))
        #expect(!command.arguments.contains("--unlock-bootloader"))
        #expect(!command.arguments.contains(where: { $0.contains("bootrom") || $0.contains("FPGA") || $0.contains("DFU") }))
        let invalid = [
            FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(pm5: false), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true),
            FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(transport: .ble), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true),
            FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(transport: .wifi), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true),
            FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(), bootloader: bootloader, platformIsMacOS: false, userInitiated: true, operationIsExclusive: true),
            FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(), bootloader: bootloader, platformIsMacOS: true, userInitiated: false, operationIsExclusive: true),
            FirmwareUpdateGate(target: good.target, activeRuntime: active, profile: profile(), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: false),
            FirmwareUpdateGate(target: .restore(older, .production), activeRuntime: active, profile: profile(), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true)
        ]
        for gate in invalid {
            #expect(throws: (any Error).self) { try gate.validate() }
        }
    }

    @Test func restorePostVerificationRejectsWrongTargetAndAcceptsMatchingTarget() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let older = candidate(version: 22000, revision: String(repeating: "a", count: 40))
        let catalog = FirmwareRestoreCatalog(approved: [older])
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: catalog.approvedSources)
        let installed = try install(candidate: older, store: store, in: root.appending(path: "staged"))
        let active = try FirmwareRuntimeActivator(store: store, verifier: FixtureVerifier(approvedSources: catalog.approvedSources)).activate(installed, set: older.set)
        let usb = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000, vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101"])
        let bootloader = VerifiedBootloader(original: usb, current: usb, endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101"), diagnostic: "Device is running the bootloader.")
        let gate = FirmwareUpdateGate(target: .restore(older, catalog), activeRuntime: active, profile: profile(), bootloader: bootloader, platformIsMacOS: true, userInitiated: true, operationIsExclusive: true)
        var mismatch = verifyingWorkflow(gate: gate)
        try mismatch.verifyUpdatedDevice(profile(client: "v4.22000", firmware: "v4.23346"), currentUSB: usb, gate: gate)
        #expect(mismatch.phase == .failed)
        #expect(mismatch.failure == .firmwareMismatch)
        var good = verifyingWorkflow(gate: gate)
        try good.verifyUpdatedDevice(profile(client: "v4.22000", firmware: "v4.22000"), currentUSB: usb, gate: gate)
        #expect(good.phase == .complete)
        #expect(good.installedFirmware == "v4.22000")
    }

    private func verifyingWorkflow(gate: FirmwareUpdateGate) -> FirmwareUpdateWorkflow {
        var workflow = FirmwareUpdateWorkflow()
        for phase in [FirmwareUpdatePhase.preparing, .ready, .awaitingBootloader, .verifyingBootloader, .bootloaderReady, .awaitingConfirmation] {
            try! workflow.advance(to: phase)
        }
        try! workflow.advance(to: .installing, gate: gate)
        try! workflow.advance(to: .waitingForReconnect)
        try! workflow.advance(to: .verifying)
        return workflow
    }

    private func profile(pm5: Bool = true, transport: ConnectionTransport = .usb, client: String = "v4.23346", firmware: String = "v4.23346") -> DeviceProfile {
        DeviceProfile(
            hardware: DeviceHardwareIdentity(family: pm5 ? .proxmark : .compatible, model: pm5 ? "Proxmark5" : nil, variant: pm5 ? "PM5" : nil, microcontroller: pm5 ? "AT32F437" : nil, fpga: nil, flash: nil, externalFlash: nil),
            firmware: DeviceFirmwareIdentity(name: "Iceman", version: firmware, branch: "master", revision: nil, buildDate: nil, bootromVersion: nil, osVersion: firmware, compiler: nil, clientVersion: client),
            connection: DeviceConnectionIdentity(transport: transport, endpoint: "/dev/cu.usbmodem2101", state: .connected),
            capabilities: pm5 ? [.firmwareManagement] : []
        )
    }

    private struct NoProcessRunner: FirmwareProcessRunning {
        func run(executable: URL, arguments: [String], directory: URL) async throws -> FirmwareProcessResult {
            Issue.record("No process should launch")
            return FirmwareProcessResult(exitCode: 1, output: "")
        }
    }

    private func release(_ tag: String) -> RRGRelease { RRGRelease(tagName: tag, name: tag, publishedAt: nil) }

    private func candidate(version: Int, revision: String) -> ApprovedPM5Firmware {
        let releaseVersion = IcemanReleaseVersion(major: 4, release: version)
        let tag = releaseVersion.description
        return ApprovedPM5Firmware(
            set: FirmwareCompatibilitySet(identifier: "fixture-pm5-" + tag, release: SupportedFirmwareRelease(version: releaseVersion, nickname: "Fixture", releaseDate: "2026-01-01", upstreamRevision: String(revision.prefix(7)), targetHardware: .proxmark5), requiredClientVersion: releaseVersion, requiredDeviceFirmwareVersion: releaseVersion, package: nil),
            source: FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository, tag: tag, revision: revision, platform: "PM5")
        )
    }

    private func install(candidate: ApprovedPM5Firmware, store: FirmwareRuntimeStore, in directory: URL) throws -> InstalledFirmwareRuntime {
        let paths: [(FirmwareComponent, String)] = [(.client, "client/proxmark3"), (.fullimage, "firmware/fullimage.elf"), (.bootrom, "firmware/bootrom.elf"), (.clientResources, "client/resources.txt")]
        for (_, path) in paths {
            let file = directory.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((candidate.identifier + path).utf8).write(to: file)
        }
        let manifest = LocalFirmwareManifest(compatibilitySetIdentifier: candidate.identifier, source: candidate.source, clientVersion: candidate.set.release.version.description, deviceFirmwareVersion: candidate.set.release.version.description, components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: directory) }, preparationStatus: .verified, createdAt: .now)
        return try store.install(staged: directory, manifest: manifest, set: candidate.set)
    }

    private func temporaryRoot() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }

    private struct FixtureListing: RRGReleaseListing {
        let releasesValue: [RRGRelease]
        let revisions: [String: String]
        let supported: Set<String>
        init(releases: [RRGRelease], revisions: [String: String], supported: Set<String>) {
            releasesValue = releases
            self.revisions = revisions
            self.supported = supported
        }
        func releases() async throws -> [RRGRelease] { releasesValue }
        func revision(for tag: String) async throws -> String { revisions[tag] ?? "" }
        func supportsPM5(revision: String) async throws -> Bool { supported.contains(revision) }
    }

    private final class FixtureAcquirer: FirmwareSourceAcquiring {
        var acquired: [FirmwareSourceIdentity] = []
        func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource {
            acquired.append(identity)
            return RetrievedFirmwareSource(identity: identity, directory: directory)
        }
    }

    private final class FixturePreparer: FirmwareCompatibilityPreparing {
        let fail: Bool
        var prepared: [FirmwareCompatibilitySet] = []
        init(fail: Bool = false) { self.fail = fail }
        func prepare(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet, into directory: URL) async throws -> LocalFirmwareManifest {
            if fail { throw FirmwarePreparationError.buildFailed }
            prepared.append(set)
            let paths: [(FirmwareComponent, String)] = [(.client, "client/proxmark3"), (.fullimage, "firmware/fullimage.elf"), (.bootrom, "firmware/bootrom.elf"), (.clientResources, "client/resources.txt")]
            for (_, path) in paths {
                let file = directory.appending(path: path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: file)
            }
            return LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: source.identity, clientVersion: set.release.version.description, deviceFirmwareVersion: set.release.version.description, components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: directory) }, preparationStatus: .verified, createdAt: .now)
        }
    }

    private struct FixtureVerifier: FirmwareClientVerifying {
        let approvedSources: [FirmwareSourceIdentity]
        func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
            try runtime.manifest.verify(in: runtime.directory, set: set, approvedSources: approvedSources)
        }
    }
}
