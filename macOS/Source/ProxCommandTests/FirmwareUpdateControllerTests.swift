import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwareUpdateControllerTests {
    private var baselineCandidate: ApprovedPM5Firmware {
        ApprovedPM5Firmware(set: FirmwareCatalog.local.historicalRestoreBaseline, source: .supported)
    }
    @Test func sourceConsentAndPreparationNeverAuthorizeFlashOrChangeInstalledIdentity() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = root.appending(path: "fixture-client")
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let transport = SimulatedTransport(output: try liveVersion(), endpoints: [
            ConnectionEndpoint(transport: .usb, address: "/dev/cu.fixture")])
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        let installed = try #require(connection.deviceProfile)
        let source = SimulatedSource()
        let builder = SimulatedPreparer()
        let probe = SequencedBootloaderProbe()
        let runner = SimulatedFlashRunner {}
        let service = FirmwarePreparationService(acquirer: source, preparer: builder,
            store: FirmwareRuntimeStore(root: root.appending(path: "runtimes")),
            clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]))
        let controller = FirmwareUpdateController(discovery: SimulatedUSBInventory(devices: []),
            bootloaderProbe: probe, preparation: service,
            executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]),
                payloadVerifier: HostFixturePayloadVerifier()), payloadVerifier: HostFixturePayloadVerifier())
        let selection = controller.sourceSelection
        selection.select(.development)
        selection.cancel()
        #expect(selection.channel == .stable)
        #expect(source.acquired.isEmpty && builder.prepared.isEmpty && runner.calls.isEmpty)
        #expect(probe.calls == 0)
        selection.select(.development)
        selection.consentChecked = true
        selection.approve()
        #expect(source.acquired.isEmpty && builder.prepared.isEmpty && runner.calls.isEmpty)
        #expect(selection.target(latest: nil) == nil)
        selection.version = .frostyLemon
        let target = try #require(selection.target(latest: nil))
        await controller.prepareSource(connection: connection, target: target)
        #expect(controller.workflow.phase == .ready)
        #expect(source.acquired == [.supported])
        #expect(builder.prepared == [target.set])
        #expect(probe.calls == 0)
        #expect(runner.calls.isEmpty)
        #expect(!connection.firmwareOperationActive)
        await controller.install(connection: connection, confirmed: false)
        #expect(runner.calls.isEmpty)
        #expect(probe.calls == 0)
        #expect(connection.deviceProfile == installed)
        selection.version = .latestDevelopment
        selection.select(.stable)
        #expect(selection.target(latest: nil) == nil)
        #expect(connection.deviceProfile == installed)
    }

    @Test func inapplicableFullimageStopsBeforeBootloaderGuidance() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = root.appending(path: "client")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let device = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000,
                                       vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101"])
        let transport = SimulatedTransport(output: try liveVersion(),
                                           endpoints: [ConnectionEndpoint(transport: .usb, address: device.addresses[0])])
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        let service = FirmwarePreparationService(acquirer: SimulatedSource(), preparer: SimulatedPreparer(),
            store: FirmwareRuntimeStore(root: root.appending(path: "installed")),
            clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]))
        let probe = SequencedBootloaderProbe()
        let runner = SimulatedFlashRunner {}
        let controller = FirmwareUpdateController(discovery: SimulatedUSBInventory(devices: [device]),
            bootloaderProbe: probe, preparation: service,
            executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: [.supported])))
        await controller.prepareRestore(connection: connection, candidate: baselineCandidate,
                                        catalog: .production)
        #expect(controller.workflow.phase == .preparationFailed)
        controller.continueToBootloader(connection: connection)
        #expect(controller.workflow.failure == .preparationFailed)
        #expect(controller.diagnostics.contains("Fullimage"))
        #expect(probe.calls == 0)
        #expect(runner.calls.isEmpty)
        #expect(!connection.firmwareOperationActive)
    }

    @Test func secondBootloaderProbeFailureStopsBeforeFlashAndPreservesStage() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = root.appending(path: "client")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let device = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000,
                                       vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101"])
        let inventory = SimulatedUSBInventory(devices: [device])
        let transport = SimulatedTransport(output: try liveVersion(),
                                           endpoints: [ConnectionEndpoint(transport: .usb, address: device.addresses[0])])
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        let service = FirmwarePreparationService(acquirer: SimulatedSource(), preparer: SimulatedPreparer(),
            store: FirmwareRuntimeStore(root: root.appending(path: "installed")),
            clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]))
        let probe = SequencedBootloaderProbe()
        let runner = SimulatedFlashRunner {}
        let controller = FirmwareUpdateController(discovery: inventory, bootloaderProbe: probe,
            preparation: service, executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]),
                payloadVerifier: HostFixturePayloadVerifier()),
            payloadVerifier: HostFixturePayloadVerifier())
        await controller.prepareRestore(connection: connection, candidate: baselineCandidate,
                                        catalog: .production)
        controller.continueToBootloader(connection: connection)
        await controller.checkBootloader(connection: connection)
        #expect(controller.workflow.phase == .awaitingConfirmation)
        await controller.install(connection: connection, confirmed: true)
        #expect(probe.calls == 2)
        #expect(controller.workflow.failure == .bootloaderVerificationFailed)
        #expect(controller.diagnostics.contains("Stage: pre-flash bootloader recheck"))
        #expect(controller.diagnostics.contains("probe file missing"))
        #expect(runner.calls.isEmpty)
        #expect(!connection.firmwareOperationActive)
    }

    @Test func ambiguousPM5AtFinalBootloaderCheckCannotReachFlashRunner() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = root.appending(path: "client")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let device = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000,
                                       vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101"])
        let inventory = SimulatedUSBInventory(devices: [device])
        let transport = SimulatedTransport(output: try liveVersion(),
                                           endpoints: [ConnectionEndpoint(transport: .usb, address: device.addresses[0])])
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        let service = FirmwarePreparationService(acquirer: SimulatedSource(), preparer: SimulatedPreparer(),
            store: FirmwareRuntimeStore(root: root.appending(path: "installed")),
            clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]))
        let probe = SequencedBootloaderProbe(failOnSecond: false)
        let runner = SimulatedFlashRunner {}
        let controller = FirmwareUpdateController(discovery: inventory, bootloaderProbe: probe,
            preparation: service, executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]),
                payloadVerifier: HostFixturePayloadVerifier()),
            payloadVerifier: HostFixturePayloadVerifier())
        await controller.prepareRestore(connection: connection, candidate: baselineCandidate,
                                        catalog: .production)
        controller.continueToBootloader(connection: connection)
        await controller.checkBootloader(connection: connection)
        #expect(controller.workflow.phase == .awaitingConfirmation)
        inventory.devicesNow = [device, device]
        await controller.install(connection: connection, confirmed: true)
        #expect(controller.workflow.failure == .ambiguousDevice)
        #expect(controller.diagnostics.contains("More than one matching PM5 USB device"))
        #expect(probe.calls == 1)
        #expect(runner.calls.isEmpty)
        #expect(!connection.firmwareOperationActive)
    }

    @Test(arguments: [false, true]) func unmappedInstalledBuildUpdatesWithoutRecoverySet(retryVerification: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = root.appending(path: "bundled-proxmark3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)

        let original = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000, vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101", "/dev/tty.usbmodem2101"])
        let returned = FirmwareUSBDevice(serialNumber: original.serialNumber, locationID: original.locationID, vendorID: original.vendorID, productID: original.productID, addresses: ["/dev/tty.usbmodem3101"])
        let inventory = SimulatedUSBInventory(devices: [original])
        let transport = SimulatedTransport(output: try liveVersion(), endpoints: original.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) })
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        #expect(connection.deviceProfile?.isFirmwareManagementEligible == true)
        #expect(connection.deviceProfile?.firmware.version == "v4.21611-1714-gf76ae2b3f-suspect")

        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"))
        #expect(!FileManager.default.fileExists(atPath: store.root.path))
        let source = SimulatedSource()
        let preparer = SimulatedPreparer()
        var finalPreflight: [String] = []
        let clientVerifier = SimulatedClientVerifier(approvedSources: [.supported],
                                                     onVerify: { finalPreflight.append("client") })
        let fullimageVerifier = RecordingPayloadVerifier { finalPreflight.append("fullimage") }
        let service = FirmwarePreparationService(acquirer: source, preparer: preparer, store: store,
                                                 clientVerifier: clientVerifier)
        let runner = SimulatedFlashRunner {
            finalPreflight.append("flash")
            #expect(connection.firmwareOperationActive)
            #expect(!connection.isActive)
            inventory.devicesNow = [returned]
            transport.endpoints = returned.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) }
            transport.output = try! liveVersion()
                .replacingOccurrences(of: "Iceman/master/release (git)-suspect  0cf15dcf2", with: "Iceman/master/v4.23346  7f393a07")
                .replacingOccurrences(of: "OS......... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2", with: "OS......... Iceman/master/v4.23346 2026-09-22 08:46:11 7f393a07")
            if retryVerification { transport.output = try! liveVersion() }
        }
        let bootloaderProbe = SequencedBootloaderProbe(failOnSecond: false,
                                                       onVerify: { finalPreflight.append("bootloader") })
        let controller = FirmwareUpdateController(
            discovery: inventory,
            bootloaderProbe: bootloaderProbe,
            preparation: service,
            executor: FirmwareExecutor(runner: runner, clientVerifier: clientVerifier,
                                       payloadVerifier: fullimageVerifier),
            payloadVerifier: fullimageVerifier
        )

        await controller.prepareRestore(connection: connection, candidate: baselineCandidate,
                                        catalog: .production)
        #expect(controller.workflow.phase == .ready)
        #expect(source.acquired == [.supported])
        #expect(preparer.prepared == [FirmwareCatalog.local.latestSupported])
        #expect(try store.retained(set: FirmwareCatalog.local.latestSupported) != nil)
        #expect(!FileManager.default.fileExists(atPath: store.root.appending(path: "v4.21611").path))
        #expect(runner.calls.isEmpty)
        #expect(controller.isUsingRuntime(FirmwareCatalog.local.latestSupported))
        controller.cancel(connection: connection)
        #expect(controller.workflow.phase == .cancelled)
        #expect(try store.retained(set: FirmwareCatalog.local.latestSupported) != nil)
        #expect(!controller.isUsingRuntime(FirmwareCatalog.local.latestSupported))
        await controller.prepareRestore(connection: connection, candidate: baselineCandidate,
                                        catalog: .production)
        #expect(controller.workflow.phase == .ready)
        #expect(source.acquired == [.supported])
        controller.continueToBootloader(connection: connection)
        #expect(controller.workflow.phase == .awaitingBootloader)
        #expect(runner.calls.isEmpty)
        await controller.checkBootloader(connection: connection)
        #expect(controller.workflow.phase == .awaitingConfirmation)
        #expect(runner.calls.isEmpty)
        await controller.install(connection: connection, confirmed: false)
        #expect(runner.calls.isEmpty)
        finalPreflight.removeAll()
        await controller.install(connection: connection, confirmed: true)
        if retryVerification {
            #expect(controller.workflow.phase == .failed && controller.workflow.transferFinished)
            #expect(controller.canRetryVerification)
            #expect(runner.calls.count == 1)
            transport.output = versionOutput("v4.23346")
            await controller.verifyInstallation(connection: connection)
            #expect(runner.calls.count == 1)
            #expect(!controller.canRetryVerification)
        }
        #expect(controller.workflow.phase == .complete, "\(String(describing: controller.workflow.failure)): \(controller.workflow.diagnostic); \(connection.errorMessage ?? "")")
        #expect(controller.workflow.installedFirmware == "v4.23346")
        #expect(bootloaderProbe.calls == 2)
        #expect(Array(finalPreflight.prefix(3)) == ["bootloader", "client", "fullimage"])
        #expect(finalPreflight.filter { $0 == "flash" }.count == 1)
        #expect(runner.calls.count == 1)
        #expect(runner.calls[0].arguments == ["/dev/cu.usbmodem2101", "--flash", "--image", store.root.appending(path: "v4.23346/firmware/fullimage.elf").path])
        #expect(!runner.calls[0].arguments.contains("--unlock-bootloader"))
        #expect(!runner.calls[0].arguments.contains("--force"))
        #expect(!runner.calls[0].arguments.contains(where: { $0.contains("bootrom") || $0.contains("FPGA") }))
        #expect(!connection.firmwareOperationActive)
        #expect(connection.status == .connected)
    }

    @Test func downloadedOlderRestoreReusesSharedGuardedFullimagePath() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = root.appending(path: "bundled-proxmark3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let oldVersion = IcemanReleaseVersion(major: 4, release: 22000)
        let revision = String(repeating: "a", count: 40)
        let candidate = ApprovedPM5Firmware(
            set: FirmwareCompatibilitySet(identifier: "fixture-pm5-v4.22000", release: SupportedFirmwareRelease(version: oldVersion, nickname: "Fixture", releaseDate: "2026-01-01", upstreamRevision: String(revision.prefix(7)), targetHardware: .proxmark5), requiredClientVersion: oldVersion, requiredDeviceFirmwareVersion: oldVersion, package: nil),
            source: FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository, tag: oldVersion.description, revision: revision, platform: "PM5")
        )
        let catalog = FirmwareRestoreCatalog(approved: [ApprovedPM5Firmware(set: FirmwareCatalog.local.latestSupported, source: .supported), candidate])
        let original = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000, vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101", "/dev/tty.usbmodem2101"])
        let returned = FirmwareUSBDevice(serialNumber: original.serialNumber, locationID: original.locationID, vendorID: original.vendorID, productID: original.productID, addresses: ["/dev/tty.usbmodem3101"])
        let inventory = SimulatedUSBInventory(devices: [original])
        let transport = SimulatedTransport(output: versionOutput("v4.23346"), endpoints: original.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) })
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        #expect(connection.deviceProfile?.firmware.version == "v4.23346")
        let store = FirmwareRuntimeStore(root: root.appending(path: "installed"), approvedSources: catalog.approvedSources)
        let library = FirmwareRestoreLibrary(catalog: catalog, store: store)
        #expect(try library.options(installedVersion: "v4.23346", discovery: nil).first(where: { $0.candidate == candidate })?.state == .available)
        let source = SimulatedSource()
        let service = FirmwarePreparationService(acquirer: source, preparer: SimulatedPreparer(), store: store, clientVerifier: SimulatedClientVerifier(approvedSources: catalog.approvedSources))
        _ = try await service.prepare(set: candidate.set, source: candidate.source, workspace: root.appending(path: "download"))
        #expect(source.acquired == [candidate.source])
        #expect(try library.options(installedVersion: "v4.23346", discovery: nil).first(where: { $0.candidate == candidate })?.state == .downloaded)
        let runner = SimulatedFlashRunner {
            #expect(connection.firmwareOperationActive)
            #expect(!connection.isActive)
            inventory.devicesNow = [returned]
            transport.endpoints = returned.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) }
            transport.output = versionOutput("v4.22000")
        }
        let controller = FirmwareUpdateController(discovery: inventory, bootloaderProbe: SimulatedBootloaderProbe(),
            preparation: service, executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: catalog.approvedSources),
                payloadVerifier: HostFixturePayloadVerifier()),
            payloadVerifier: HostFixturePayloadVerifier())
        await controller.prepareRestore(connection: connection, candidate: candidate, catalog: catalog)
        #expect(controller.workflow.phase == .ready)
        #expect(source.acquired.count == 1)
        #expect(runner.calls.isEmpty)
        controller.continueToBootloader(connection: connection)
        await controller.checkBootloader(connection: connection)
        #expect(controller.workflow.phase == .awaitingConfirmation)
        await controller.install(connection: connection, confirmed: false)
        #expect(runner.calls.isEmpty)
        await controller.install(connection: connection, confirmed: true)
        #expect(controller.workflow.phase == .complete)
        #expect(controller.workflow.installedFirmware == "v4.22000")
        #expect(runner.calls.count == 1)
        #expect(runner.calls[0].arguments == ["/dev/cu.usbmodem2101", "--flash", "--image", store.root.appending(path: "v4.22000/firmware/fullimage.elf").path])
        #expect(!runner.calls[0].arguments.contains("--force"))
        #expect(!runner.calls[0].arguments.contains("--unlock-bootloader"))
        #expect(!runner.calls[0].arguments.contains(where: { $0.contains("bootrom") || $0.contains("FPGA") || $0.contains("DFU") }))
        #expect(connection.status == .connected)
    }

    @Test func bootloaderRejectionStopsRestoreWithoutRetryOrEscalation() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = root.appending(path: "bundled-proxmark3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let candidate = ApprovedPM5Firmware(set: FirmwareCatalog.local.latestSupported, source: .supported)
        let original = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000, vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101"])
        let transport = SimulatedTransport(output: try liveVersion(), endpoints: original.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) })
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        let catalog = FirmwareRestoreCatalog.production
        let service = FirmwarePreparationService(acquirer: SimulatedSource(), preparer: SimulatedPreparer(), store: FirmwareRuntimeStore(root: root.appending(path: "installed")), clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]))
        let runner = SimulatedFlashRunner(result: FirmwareProcessResult(exitCode: 1, output: "bootloader incompatible; image rejected")) {}
        let controller = FirmwareUpdateController(discovery: SimulatedUSBInventory(devices: [original]),
            bootloaderProbe: SimulatedBootloaderProbe(), preparation: service,
            executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]),
                payloadVerifier: HostFixturePayloadVerifier()),
            payloadVerifier: HostFixturePayloadVerifier())
        await controller.prepareRestore(connection: connection, candidate: candidate, catalog: catalog)
        controller.continueToBootloader(connection: connection)
        await controller.checkBootloader(connection: connection)
        await controller.install(connection: connection, confirmed: true)
        #expect(controller.workflow.phase == .failed)
        #expect(controller.workflow.failure == .bootloaderChangeRequired)
        #expect(controller.workflow.diagnostic.contains("bootloader incompatible"))
        #expect(runner.calls.count == 1)
        #expect(runner.calls[0].arguments == ["/dev/cu.usbmodem2101", "--flash", "--image", root.appending(path: "installed/v4.23346/firmware/fullimage.elf").path])
        #expect(!connection.firmwareOperationActive)
    }

    private func versionOutput(_ version: String) -> String {
        try! liveVersion()
            .replacingOccurrences(of: "Iceman/master/release (git)-suspect  0cf15dcf2", with: "Iceman/master/" + version + "  7f393a07")
            .replacingOccurrences(of: "OS......... Iceman/master/v4.21611-1714-gf76ae2b3f-suspect 2026-09-16 08:46:11 0cf15dcf2", with: "OS......... Iceman/master/" + version + " 2026-09-22 08:46:11 7f393a07")
    }

    private func liveVersion() throws -> String {
        let url = try #require(Bundle(for: FixtureMarker.self).url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private final class FixtureMarker {}

    private final class SimulatedUSBInventory: FirmwareUSBDiscovering {
        var devicesNow: [FirmwareUSBDevice]
        init(devices: [FirmwareUSBDevice]) { devicesNow = devices }
        func devices() -> [FirmwareUSBDevice] { devicesNow }
    }

    @Test(arguments: [false, true]) func delayedReconnectOwnsPortAndRetryDoesNotReflash(timeout: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = root.appending(path: "fixture-client")
        try Data("fixture".utf8).write(to: client)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.path)
        let initial = FirmwareUSBDevice(serialNumber: "iceman__0123456789ABCDEF", locationID: 0x14100000,
            vendorID: 0x9ac4, productID: 0x4b8f, addresses: ["/dev/cu.usbmodem2101"])
        let returned = FirmwareUSBDevice(serialNumber: initial.serialNumber, locationID: initial.locationID,
            vendorID: initial.vendorID, productID: initial.productID, addresses: ["/dev/cu.usbmodem3101"])
        let inventory = SimulatedUSBInventory(devices: [initial])
        let transport = SimulatedTransport(output: try liveVersion(), endpoints: initial.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) })
        let connection = ConnectionModel(transport: transport, clientURL: client, automaticallyConnect: false)
        connection.connect()
        let service = FirmwarePreparationService(acquirer: SimulatedSource(), preparer: SimulatedPreparer(),
            store: FirmwareRuntimeStore(root: root.appending(path: "runtime")),
            clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]))
        let runner = SimulatedFlashRunner {
            inventory.devicesNow = []
            transport.endpoints = []
            transport.output = versionOutput("v4.23346")
            transport.connectionFailures = 1
        }
        var ticks = 0
        var allowReturn = !timeout
        let controller = FirmwareUpdateController(discovery: inventory, bootloaderProbe: SimulatedBootloaderProbe(),
            preparation: service, executor: FirmwareExecutor(runner: runner,
                clientVerifier: SimulatedClientVerifier(approvedSources: [.supported]), payloadVerifier: HostFixturePayloadVerifier()),
            payloadVerifier: HostFixturePayloadVerifier(), reconnectAttempts: 6, reconnectPause: {
                #expect(connection.firmwareOperationActive)
                let count = transport.connectedExecutables.count
                connection.configureDiscovery(enabled: true, automaticConnection: true)
                #expect(transport.connectedExecutables.count == count)
                ticks += 1
                if allowReturn && ticks >= 2 {
                    inventory.devicesNow = [returned]
                    transport.endpoints = returned.addresses.map { ConnectionEndpoint(transport: .usb, address: $0) }
                }
                await Task.yield()
            })
        await controller.prepareRestore(connection: connection, candidate: baselineCandidate, catalog: .production)
        controller.continueToBootloader(connection: connection)
        await controller.checkBootloader(connection: connection)
        await controller.install(connection: connection, confirmed: true)
        if timeout {
            #expect(controller.workflow.transferFinished)
            #expect(controller.workflow.failure == .reconnectTimeout)
            #expect(controller.canRetryVerification)
            #expect(FirmwareWorkflowPresentation(workflow: controller.workflow).message.contains("does not flash again"))
            allowReturn = true
            await controller.verifyInstallation(connection: connection)
        }
        #expect(controller.workflow.phase == .complete)
        #expect(runner.calls.count == 1)
        #expect(!connection.firmwareOperationActive)
        #expect(connection.canExecute)
        #expect(connection.activeEndpoint?.address == returned.addresses[0])
        #expect(transport.closureChecks >= 3)
        #expect(transport.connectedExecutables.dropFirst().allSatisfy { $0 != client && $0.lastPathComponent == "proxmark3" })
        #expect(connection.readOnlyMode)
        connection.disconnect()
    }

    private final class SimulatedTransport: DeviceTransport {
        var onOutput: ((Data) -> Void)?
        var onExit: ((Int32) -> Void)?
        var onCommandCompleted: (() -> Void)?
        var onFailure: ((String) -> Void)?
        var output: String
        var endpoints: [ConnectionEndpoint]
        init(output: String, endpoints: [ConnectionEndpoint]) {
            self.output = output
            self.endpoints = endpoints
        }
        func availableEndpoints() -> [ConnectionEndpoint] { endpoints }
        var connectedExecutables: [URL] = []
        var closureChecks = 0
        var retiring = false
        var connectionFailures = 0
        var onConnect: (() -> Void)?
        func connect(executable: URL, endpoint: ConnectionEndpoint) throws {
            #expect(!retiring)
            connectedExecutables.append(executable)
            onConnect?()
            if connectionFailures > 0 {
                connectionFailures -= 1
                throw BWMError.unavailable("Bootloader is still re-enumerating")
            }
        }
        func waitUntilDisconnected() async throws {
            closureChecks += 1
            retiring = false
        }
        func send(_ command: DeviceCommand) throws {
            #expect(command == .version)
            onOutput?(Data(output.utf8))
            onCommandCompleted?()
        }
        func disconnect() { retiring = true }
    }

    private final class SimulatedSource: FirmwareSourceAcquiring {
        var acquired: [FirmwareSourceIdentity] = []
        func acquire(_ identity: FirmwareSourceIdentity, into directory: URL) async throws -> RetrievedFirmwareSource {
            acquired.append(identity)
            return RetrievedFirmwareSource(identity: identity, directory: directory)
        }
    }

    private final class SimulatedPreparer: FirmwareCompatibilityPreparing {
        var prepared: [FirmwareCompatibilitySet] = []
        func prepare(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet, into directory: URL) async throws -> LocalFirmwareManifest {
            prepared.append(set)
            let paths: [(FirmwareComponent, String)] = [(.client, "client/proxmark3"), (.fullimage, "firmware/fullimage.elf"), (.bootrom, "firmware/bootrom.elf"), (.clientResources, "client/resources.txt")]
            for (_, path) in paths {
                let file = directory.appending(path: path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: file)
                if path == "client/proxmark3" {
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
                }
            }
            return LocalFirmwareManifest(compatibilitySetIdentifier: set.identifier, source: source.identity, clientVersion: set.release.version.description, deviceFirmwareVersion: set.release.version.description, components: try paths.map { try LocalFirmwareManifest.record($0.0, path: $0.1, in: directory) }, preparationStatus: .verified, createdAt: .now)
        }
    }

    private struct SimulatedClientVerifier: FirmwareClientVerifying {
        let approvedSources: [FirmwareSourceIdentity]
        var onVerify: (() -> Void)? = nil
        func verify(_ runtime: InstalledFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
            onVerify?()
            try runtime.manifest.verify(in: runtime.directory, set: set, approvedSources: approvedSources)
        }
    }

    private struct RecordingPayloadVerifier: FirmwarePayloadVerifying {
        let onVerify: () -> Void
        func verify(_ runtime: ActivatedFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
            onVerify()
            try runtime.verify(set: set)
        }
    }

    private struct SimulatedBootloaderProbe: FirmwareBootloaderProbing {
        func verify(client: URL, endpoint: ConnectionEndpoint) async throws -> String { "Device is running the bootloader." }
    }

    private final class SequencedBootloaderProbe: FirmwareBootloaderProbing {
        let failOnSecond: Bool
        let onVerify: (() -> Void)?
        var calls = 0
        init(failOnSecond: Bool = true, onVerify: (() -> Void)? = nil) {
            self.failOnSecond = failOnSecond
            self.onVerify = onVerify
        }
        func verify(client: URL, endpoint: ConnectionEndpoint) async throws -> String {
            calls += 1
            onVerify?()
            if failOnSecond && calls == 2 {
                throw FirmwareWorkflowError.bootloaderVerificationFailed("One-byte probe file missing")
            }
            return "Device is running the bootloader.\nAll done"
        }
    }

    private final class SimulatedFlashRunner: FirmwareProcessRunning {
        let onFlash: () -> Void
        let result: FirmwareProcessResult
        var calls: [FirmwareFlashInvocation] = []
        init(result: FirmwareProcessResult = FirmwareProcessResult(exitCode: 0, output: "Simulated fullimage complete"), onFlash: @escaping () -> Void) {
            self.result = result
            self.onFlash = onFlash
        }
        func run(executable: URL, arguments: [String], directory: URL) async throws -> FirmwareProcessResult {
            calls.append(FirmwareFlashInvocation(executable: executable, arguments: arguments, directory: directory))
            onFlash()
            return result
        }
    }
}
