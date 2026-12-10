import Foundation
import Testing
@testable import ProxCommand

private final class FirmwareBootloaderFixtureMarker {}

private func bootloaderFrame(flags: UInt8) -> Data {
    var bytes = [UInt8](repeating: 0, count: 544)
    bytes[8] = flags
    return Data(bytes)
}

private final class BootloaderFixtureExchange: BootloaderSerialExchanging, @unchecked Sendable {
    let response: Data
    let unavailable: Bool
    private let lock = NSLock()
    private var recordedAddresses: [String] = []

    init(response: Data, unavailable: Bool = false) {
        self.response = response
        self.unavailable = unavailable
    }

    var addresses: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedAddresses
    }

    nonisolated func deviceInfo(at address: String) throws -> Data {
        lock.lock()
        recordedAddresses.append(address)
        lock.unlock()
        if unavailable { throw BootloaderCheckError.serialUnavailable }
        return response
    }
}

struct HostFixturePayloadVerifier: FirmwarePayloadVerifying {
    func verify(_ runtime: ActivatedFirmwareRuntime, set: FirmwareCompatibilitySet) throws {}
}

@MainActor
struct FirmwareUpdateWorkflowTests {
    private let set = FirmwareCatalog.local.latestSupported

    @Test func sourcePinAndCatalogRejectSubstitution() throws {
        try FirmwareSourceIdentity.supported.validate(against: set)
        #expect(FirmwareSourceIdentity.supported.archiveURL.absoluteString.contains(FirmwareSourceIdentity.supported.revision))
        for source in [
            FirmwareSourceIdentity(repository: "https://github.com/other/proxmark3", tag: "v4.23346", revision: FirmwareSourceIdentity.supported.revision, platform: "PM5"),
            FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository, tag: "v4.23346", revision: "wrong", platform: "PM5"),
            FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository, tag: "v4.24000", revision: FirmwareSourceIdentity.supported.revision, platform: "PM5"),
            FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository, tag: "v4.23346", revision: FirmwareSourceIdentity.supported.revision, platform: "PM3")
        ] {
            #expect(throws: FirmwarePreparationError.unsupportedSource) { try source.validate(against: set) }
        }
    }

    @Test func incompleteAndModifiedArtifactsFailClosed() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let incomplete = LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: .supported, clientVersion: "v4.23346", deviceFirmwareVersion: "v4.23346", components: [], preparationStatus: .verified, createdAt: .now)
        #expect(throws: FirmwarePreparationError.missingComponent) { try incomplete.verify(in: directory, set: set) }
        let manifest = try makeManifest(in: directory)
        try manifest.verify(in: directory, set: set)
        try Data("changed".utf8).write(to: directory.appending(path: "firmware/fullimage.elf"))
        #expect(throws: FirmwarePreparationError.integrityMismatch) { try manifest.verify(in: directory, set: set) }
    }

    @Test func versionedInstallAndActivationPreserveExistingRuntime() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appending(path: "staging")
        let manifest = try makeManifest(in: staging)
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"))
        let installed = try store.install(staged: staging, manifest: manifest, set: set)
        try store.activate(installed, set: set)
        #expect(try store.active(set: set)?.manifest == manifest)
        let corrupt = root.appending(path: "corrupt")
        let corruptManifest = try makeManifest(in: corrupt)
        try Data("changed".utf8).write(to: corrupt.appending(path: "client/proxmark3"))
        #expect(throws: FirmwarePreparationError.integrityMismatch) { try store.install(staged: corrupt, manifest: corruptManifest, set: set) }
        #expect(try store.active(set: set)?.manifest == manifest)
    }

    @Test func localPreparerRejectsUnsupportedArchitecture() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let hardware = directory.appending(path: "common_arm/Makefile.hal")
        try FileManager.default.createDirectory(at: hardware.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#PLATFORM=PM5".utf8).write(to: directory.appending(path: "Makefile.platform.sample"))
        try Data("else ifeq ($(PLATFORM),PM5)\n-DPM5 -DCHIP_AT32F435_37".utf8).write(to: hardware)
        let source = RetrievedFirmwareSource(identity: .supported, directory: directory)
        do {
            _ = try await LocalPM5CompatibilityPreparer(toolchain: ManagedARMToolchain(root: directory, architecture: "unsupported")).prepare(source: source, set: set, into: directory)
            Issue.record("Preparation unexpectedly succeeded")
        } catch {
            #expect(error as? FirmwarePreparationError == .unsupportedArchitecture)
        }
    }

    @Test func normalPlanHasNoBootromOrFPGAOption() {
        #expect(FirmwareUpdatePlan.normal(for: set).setIdentifier == set.identifier)
    }

    @Test func gateRequiresPM5MacUSBIdentityExclusivityAndExplicitAction() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        try valid.validate()
        for invalid in [
            replacing(valid, profile: profile(model: nil)),
            replacing(valid, profile: profile(transport: .ble)),
            replacing(valid, profile: profile(transport: .wifi)),
            replacing(valid, platformIsMacOS: false),
            replacing(valid, userInitiated: false),
            replacing(valid, operationIsExclusive: false)
        ] {
            #expect(throws: FirmwareWorkflowError.gateNotSatisfied) { try invalid.validate() }
        }
        try Data("changed".utf8).write(to: valid.activeRuntime.runtime.clientURL)
        #expect(throws: FirmwarePreparationError.integrityMismatch) { try valid.validate() }
    }

    @Test func clientStatusAndFinalFlashRecheckFailClosedAfterClientChanges() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        let status = try #require(FirmwareClientStatus.prepared(valid.activeRuntime, set: set))
        #expect(status.validatedForInstall)
        #expect(status.executable == valid.activeRuntime.runtime.clientURL)
        let otherVersion = IcemanReleaseVersion(major: 4, release: 22000)
        let mismatched = FirmwareCompatibilitySet(
            identifier: "pm5-iceman-v4.22000",
            release: SupportedFirmwareRelease(version: otherVersion, nickname: "Fixture", releaseDate: "2026-01-01",
                                              upstreamRevision: "aaaaaaaa", targetHardware: .proxmark5),
            requiredClientVersion: otherVersion, requiredDeviceFirmwareVersion: otherVersion, package: nil)
        #expect(FirmwareClientStatus.prepared(valid.activeRuntime, set: mismatched)?.validatedForInstall == false)
        let runner = RecordingRunner(result: FirmwareProcessResult(exitCode: 0, output: "simulated"), makeDump: false)
        let executor = FirmwareExecutor(runner: runner, clientVerifier: FixtureClientVerifier(),
                                        payloadVerifier: HostFixturePayloadVerifier())
        try Data("changed".utf8).write(to: valid.activeRuntime.runtime.clientURL)
        #expect(FirmwareClientStatus.prepared(valid.activeRuntime, set: set)?.validatedForInstall == false)
        do {
            _ = try await executor.flash { valid }
            Issue.record("Changed client reached the flash runner")
        } catch { }
        #expect(runner.calls.isEmpty)
    }

    @Test func aliasesOfOnePhysicalDeviceMatchAndWrongOrAmbiguousDevicesFail() {
        let initial = usb(addresses: ["/dev/cu.usbmodem2101", "/dev/tty.usbmodem2101"])
        let changed = usb(addresses: ["/dev/tty.usbmodem3101", "/dev/cu.usbmodem3101"])
        guard case .matched(let found) = FirmwareUSBMatcher.match(original: initial, current: [changed]) else {
            Issue.record("Expected the same physical USB device")
            return
        }
        #expect(found.preferredAddress == "/dev/cu.usbmodem3101")
        #expect(FirmwareUSBMatcher.match(original: initial, current: []) == .disconnected)
        #expect(FirmwareUSBMatcher.match(original: initial, current: [usb(serial: "iceman__0000000000000001")]) == .wrongDevice)
        #expect(FirmwareUSBMatcher.match(original: initial, current: [changed, changed]) == .ambiguous)
    }

    @Test func liveBootloaderSequenceUsesRepeatableDeviceInfoInsteadOfDumpMemory() async throws {
        let bundle = Bundle(for: FirmwareBootloaderFixtureMarker.self)
        let initialURL = try #require(bundle.url(forResource: "pm5-bootloader-initial-live", withExtension: "txt"))
        let recheckURL = try #require(bundle.url(forResource: "pm5-bootloader-recheck-live", withExtension: "txt"))
        let initial = try String(contentsOf: initialURL, encoding: .utf8)
        let recheck = try String(contentsOf: recheckURL, encoding: .utf8)
        #expect(initial.contains("Device is running the bootloader."))
        #expect(initial.contains("Saved 1 bytes"))
        #expect(recheck.contains("Could not get device info."))
        #expect(recheck.contains("Stage: pre-flash bootloader recheck"))
        let exchange = BootloaderFixtureExchange(response: bootloaderFrame(flags: 0xF5))
        let probe = SerialBootloaderProbe(exchange: exchange)
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")
        for _ in 0..<2 {
            let result = try await probe.verify(client: URL(fileURLWithPath: "/tmp/client/proxmark3"), endpoint: endpoint)
            #expect(result.contains("bootloader device-info verified"))
        }
        #expect(exchange.addresses == [endpoint.address, endpoint.address])
    }

    @Test func directBootloaderDeviceInfoFailsClosedForMissingWrongAndNormalRuntime() async throws {
        let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem2101")
        let client = URL(fileURLWithPath: "/tmp/client/proxmark3")
        for response in [Data(), Data(repeating: 0, count: 544), bootloaderFrame(flags: 0x09)] {
            let probe = SerialBootloaderProbe(exchange: BootloaderFixtureExchange(response: response))
            do {
                _ = try await probe.verify(client: client, endpoint: endpoint)
                Issue.record("Invalid bootloader response passed")
            } catch {
                #expect(error is BootloaderCheckError)
            }
        }
        let missing = SerialBootloaderProbe(exchange: BootloaderFixtureExchange(response: bootloaderFrame(flags: 0xF5), unavailable: true))
        await #expect(throws: BootloaderCheckError.self) {
            _ = try await missing.verify(client: client, endpoint: endpoint)
        }
    }

    @Test func executorUsesOnlyVerifiedFullimageAndRechecksBeforeLaunch() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        let runner = RecordingRunner(result: FirmwareProcessResult(exitCode: 0, output: "flash complete"), makeDump: false)
        let executor = FirmwareExecutor(runner: runner, clientVerifier: FixtureClientVerifier(),
                                        payloadVerifier: HostFixturePayloadVerifier())
        let expected = try executor.invocation(for: valid)
        #expect(expected.executable == valid.activeRuntime.runtime.clientURL)
        #expect(expected.arguments == ["/dev/cu.usbmodem3101", "--flash", "--image", valid.activeRuntime.runtime.fullimageURL.path])
        #expect(!expected.arguments.contains("--unlock-bootloader"))
        #expect(!expected.arguments.contains("--force"))
        #expect(!expected.arguments.contains(valid.activeRuntime.runtime.directory.appending(path: "firmware/bootrom.elf").path))
        let outcome = try await executor.flash { valid }
        #expect(outcome.output == "flash complete")
        #expect(runner.calls.count == 1)
        do {
            _ = try await executor.flash { replacing(valid, userInitiated: false) }
            Issue.record("Changed eligibility was accepted")
        } catch {
            #expect(error as? FirmwareWorkflowError == .gateNotSatisfied)
        }
        #expect(runner.calls.count == 1)
        try Data("tampered".utf8).write(to: valid.activeRuntime.runtime.fullimageURL)
        #expect(throws: FirmwarePreparationError.integrityMismatch) { try executor.invocation(for: valid) }
    }

    @Test func verifiedPM5FullimageCanReachFlashRunnerWithoutOtherComponents() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        let runner = RecordingRunner(result: FirmwareProcessResult(exitCode: 0, output: "flash complete"), makeDump: false)
        let executor = FirmwareExecutor(runner: runner, clientVerifier: FixtureClientVerifier())
        let command = try executor.invocation(for: valid)
        #expect(command.arguments == [valid.bootloader.endpoint.address, "--flash", "--image",
                                       valid.activeRuntime.runtime.fullimageURL.path])
        _ = try await executor.flash { valid }
        #expect(runner.calls.count == 1)
        #expect(!command.arguments.contains { $0.contains("bootrom") || $0.contains("fpga") || $0.contains("--force") })
    }

    @Test func inapplicableFullimageFailsBeforeFlashRunner() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root, validFullimage: false)
        let runner = RecordingRunner(result: FirmwareProcessResult(exitCode: 0, output: "flash complete"), makeDump: false)
        let executor = FirmwareExecutor(runner: runner, clientVerifier: FixtureClientVerifier())
        #expect(throws: FirmwarePreparationError.invalidFullimage) { try executor.invocation(for: valid) }
        #expect(runner.calls.isEmpty)
    }

    @Test func workflowRequiresConfirmationAndVerifiesChangedReconnectPath() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        var workflow = FirmwareUpdateWorkflow()
        #expect(throws: FirmwareWorkflowError.invalidTransition) { try workflow.advance(to: .installing) }
        for phase in [FirmwareUpdatePhase.preparing, .ready, .awaitingBootloader, .verifyingBootloader, .bootloaderReady, .awaitingConfirmation] {
            try workflow.advance(to: phase)
        }
        #expect(throws: FirmwareWorkflowError.gateNotSatisfied) { try workflow.advance(to: .installing) }
        try workflow.advance(to: .installing, gate: valid)
        #expect(throws: FirmwareWorkflowError.invalidTransition) { try workflow.cancel() }
        try workflow.advance(to: .waitingForReconnect)
        #expect(workflow.phase != .complete)
        try workflow.advance(to: .verifying)
        try workflow.verifyUpdatedDevice(profile(client: "v4.23346", firmware: "v4.23346", address: "/dev/tty.usbmodem3101"), currentUSB: usb(addresses: ["/dev/tty.usbmodem3101"]), gate: valid)
        #expect(workflow.phase == .complete)
        #expect(workflow.installedFirmware == "v4.23346")
    }

    @Test func postFlashFirmwareClientAndPhysicalIdentityFailuresNeverComplete() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        for (reconnected, device, expected) in [
            (profile(client: "v4.23346", firmware: "v4.21611", address: "/dev/cu.usbmodem3101"), usb(addresses: ["/dev/cu.usbmodem3101"]), FirmwareUpdateFailure.firmwareMismatch),
            (profile(client: "v4.21611", firmware: "v4.23346", address: "/dev/cu.usbmodem3101"), usb(addresses: ["/dev/cu.usbmodem3101"]), .clientVersionMismatch),
            (profile(client: "v4.23346", firmware: "v4.23346", address: "/dev/cu.usbmodem3101"), usb(serial: "iceman__0000000000000001", addresses: ["/dev/cu.usbmodem3101"]), .wrongDevice)
        ] {
            var workflow = readyToVerify(gate: valid)
            try workflow.verifyUpdatedDevice(reconnected, currentUSB: device, gate: valid)
            #expect(workflow.phase == .failed)
            #expect(workflow.failure == expected)
            #expect(!workflow.diagnostic.isEmpty)
        }
    }

    @Test func cancellationBeforeFlashAndFailureDiagnosticsArePreserved() throws {
        var workflow = FirmwareUpdateWorkflow()
        try workflow.advance(to: .preparing)
        try workflow.advance(to: .ready)
        try workflow.advance(to: .awaitingBootloader)
        try workflow.cancel()
        #expect(workflow.phase == .cancelled)
        #expect(throws: FirmwareWorkflowError.invalidTransition) { try workflow.advance(to: .installing) }
        var failed = FirmwareUpdateWorkflow()
        try failed.advance(to: .preparing)
        failed.fail(.preparationFailed, diagnostic: "source archive unavailable")
        #expect(failed.phase == .preparationFailed)
        #expect(failed.diagnostic == "source archive unavailable")
    }

    @Test func transferPendingAndRetryNeverClaimVerifiedSuccess() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try gate(in: root)
        var workflow = readyToVerify(gate: valid)
        workflow.fail(.reconnectTimeout, diagnostic: "fixture timeout")
        let presentation = FirmwareWorkflowPresentation(workflow: workflow)
        #expect(presentation.title == "Firmware Installed — Verification Needed")
        #expect(!presentation.message.contains("No firmware was written"))
        try workflow.resumeVerification()
        #expect(workflow.phase == .waitingForReconnect)
        #expect(throws: FirmwareWorkflowError.invalidTransition) { try workflow.advance(to: .installing, gate: valid) }
        try workflow.advance(to: .verifying)
        try workflow.verifyUpdatedDevice(profile(client: "v4.23346", firmware: "v4.23346", address: "/dev/cu.usbmodem3101"),
                                         currentUSB: usb(addresses: ["/dev/cu.usbmodem3101"]), gate: valid)
        #expect(FirmwareWorkflowPresentation(workflow: workflow).title == "Main Firmware Updated")
    }

    @Test func preflashFailureSaysUnchangedAndCannotRetryVerification() throws {
        var workflow = FirmwareUpdateWorkflow()
        try workflow.advance(to: .preparing)
        workflow.fail(.clientVerificationFailed, diagnostic: "synthetic internal error")
        let presentation = FirmwareWorkflowPresentation(workflow: workflow)
        #expect(presentation.message.contains("No firmware was written"))
        #expect(!presentation.message.contains("synthetic internal error"))
        #expect(throws: FirmwareWorkflowError.invalidTransition) { try workflow.resumeVerification() }
        #expect(presentation.stages.allSatisfy { !$0.0.contains("%") && !$0.1.contains("%") })
    }

    private func readyToVerify(gate: FirmwareUpdateGate) -> FirmwareUpdateWorkflow {
        var workflow = FirmwareUpdateWorkflow()
        for phase in [FirmwareUpdatePhase.preparing, .ready, .awaitingBootloader, .verifyingBootloader, .bootloaderReady, .awaitingConfirmation] {
            try! workflow.advance(to: phase)
        }
        try! workflow.advance(to: .installing, gate: gate)
        try! workflow.advance(to: .waitingForReconnect)
        try! workflow.advance(to: .verifying)
        return workflow
    }

    private func gate(in root: URL, validFullimage: Bool = true) throws -> FirmwareUpdateGate {
        let staging = root.appending(path: "staging")
        let manifest = try makeManifest(in: staging, validFullimage: validFullimage)
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"))
        let installed = try store.install(staged: staging, manifest: manifest, set: set)
        let active = try FirmwareRuntimeActivator(store: store, verifier: FixtureClientVerifier()).activate(installed, set: set)
        let initial = usb(addresses: ["/dev/cu.usbmodem2101", "/dev/tty.usbmodem2101"])
        let current = usb(addresses: ["/dev/cu.usbmodem3101", "/dev/tty.usbmodem3101"])
        let bootloader = VerifiedBootloader(original: initial, current: current, endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem3101"), diagnostic: "Device is running the bootloader.")
        let candidate = ApprovedPM5Firmware(set: set, source: .supported)
        return FirmwareUpdateGate(target: .restore(candidate, .production), activeRuntime: active,
                                  profile: profile(), bootloader: bootloader, platformIsMacOS: true,
                                  userInitiated: true, operationIsExclusive: true)
    }

    private func replacing(_ gate: FirmwareUpdateGate, profile: DeviceProfile? = nil, platformIsMacOS: Bool? = nil, userInitiated: Bool? = nil, operationIsExclusive: Bool? = nil) -> FirmwareUpdateGate {
        FirmwareUpdateGate(target: gate.target, activeRuntime: gate.activeRuntime, profile: profile ?? gate.profile, bootloader: gate.bootloader, platformIsMacOS: platformIsMacOS ?? gate.platformIsMacOS, userInitiated: userInitiated ?? gate.userInitiated, operationIsExclusive: operationIsExclusive ?? gate.operationIsExclusive)
    }

    private func usb(serial: String = "iceman__0123456789ABCDEF", addresses: [String] = ["/dev/cu.usbmodem2101"]) -> FirmwareUSBDevice {
        FirmwareUSBDevice(serialNumber: serial, locationID: 0x14100000, vendorID: 0x9ac4, productID: 0x4b8f, addresses: addresses)
    }

    private func profile(model: String? = "Proxmark5", transport: ConnectionTransport = .usb, client: String = "v4.21611", firmware: String = "v4.21611", address: String = "/dev/cu.usbmodem2101") -> DeviceProfile {
        DeviceProfile(
            hardware: DeviceHardwareIdentity(family: model == nil ? .compatible : .proxmark, model: model, variant: model == nil ? nil : "PM5", microcontroller: model == nil ? nil : "AT32F437", fpga: nil, flash: nil, externalFlash: nil),
            firmware: DeviceFirmwareIdentity(name: "Iceman", version: firmware, branch: "master", revision: nil, buildDate: nil, bootromVersion: nil, osVersion: firmware, compiler: nil, clientVersion: client),
            connection: DeviceConnectionIdentity(transport: transport, endpoint: transport == .usb ? address : "wireless", state: .connected),
            capabilities: model == nil ? [] : [.firmwareManagement]
        )
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private func makeManifest(in directory: URL, validFullimage: Bool = true) throws -> LocalFirmwareManifest {
        let paths: [(FirmwareComponent, String)] = [(.client, "client/proxmark3"), (.fullimage, "firmware/fullimage.elf"), (.bootrom, "firmware/bootrom.elf"), (.clientResources, "client/resources.txt")]
        for (_, path) in paths {
            let file = directory.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if path == "firmware/fullimage.elf", validFullimage {
                var header = Data(repeating: 0, count: 20)
                header.replaceSubrange(0..<6, with: [0x7f, 0x45, 0x4c, 0x46, 0x01, 0x01])
                header[16] = 0x02
                header[18] = 0x28
                try header.write(to: file)
            } else {
                try Data(path.utf8).write(to: file)
            }
            if path == "client/proxmark3" {
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
        }
        return LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: .supported, clientVersion: "v4.23346", deviceFirmwareVersion: "v4.23346", components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: directory) }, preparationStatus: .verified, createdAt: .now)
    }

    private struct FixtureClientVerifier: FirmwareClientVerifying {
        func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
            try runtime.manifest.verify(in: runtime.directory, set: set)
        }
    }

    private final class RecordingRunner: FirmwareProcessRunning {
        let result: FirmwareProcessResult
        let makeDump: Bool
        var calls: [FirmwareFlashInvocation] = []

        init(result: FirmwareProcessResult, makeDump: Bool) {
            self.result = result
            self.makeDump = makeDump
        }

        func run(executable: URL, arguments: [String], directory: URL) async throws -> FirmwareProcessResult {
            calls.append(FirmwareFlashInvocation(executable: executable, arguments: arguments, directory: directory))
            if makeDump, let index = arguments.firstIndex(of: "--dumpmem"), index + 1 < arguments.count {
                try Data([0]).write(to: URL(fileURLWithPath: arguments[index + 1]))
            }
            return result
        }
    }
}
