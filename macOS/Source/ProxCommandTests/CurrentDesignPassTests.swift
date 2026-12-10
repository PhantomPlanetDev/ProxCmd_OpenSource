import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct CurrentDesignPassTests {
    private let csn = "70 CF 52 1A FE FF 12 E0"

    private func profile(firmware: String, client: String, state: ConnectionStatus = .connected) -> DeviceProfile {
        DeviceProfile(hardware: DeviceHardwareIdentity(family: .proxmark, model: "Proxmark5",
                                                        variant: nil, microcontroller: nil, fpga: nil,
                                                        flash: nil, externalFlash: nil),
                      firmware: DeviceFirmwareIdentity(name: "Iceman", version: firmware, branch: "master",
                                                       revision: nil, buildDate: nil, bootromVersion: nil,
                                                       osVersion: firmware, compiler: nil, clientVersion: client),
                      connection: DeviceConnectionIdentity(transport: .usb,
                                                           endpoint: "/dev/cu.fixture", state: state),
                      capabilities: [.scan, .cardInformation, .firmwareManagement])
    }

    private func card(name: String = "Card", technology: String = "iCLASS / PicoPass",
                      formFactor: String? = nil) -> SavedCard {
        SavedCard(id: UUID(), name: name, formFactor: formFactor,
                  identity: PhysicalCardIdentity(technology: technology, frequency: .hf, identifier: csn),
                  scanRawOutput: "scan", readRawOutput: "", createdAt: .now, lastSeenAt: .now)
    }

    private func capture(regions: [DeepCaptureRegion], identifier: String? = nil) -> DeepCapture {
        DeepCapture(id: UUID(), technology: "iCLASS / PicoPass", physicalIdentifier: identifier ?? csn,
                    commandID: DeviceCommand.iclassDump.id, captureType: "Block memory", authenticated: false,
                    coverage: .partial, regions: regions, readerFamily: .proxmark5,
                    timestamp: .now, rawOutput: "source output")
    }

    @Test func gitDescriptionParsesReleaseDevelopmentAndDirtyWithoutInventingRevision() {
        let release = RRGGitDescription.parse("v4.23346")
        #expect(release?.distance == nil)
        #expect(release?.compactRevision == nil)
        #expect(RRGGitDescription.parse("v4.23346-0-gdc0110c")?.compactRevision == nil)
        let development = RRGGitDescription.parse("Iceman/master/v4.23346-123-gabcdef123")
        #expect(development?.distance == 123)
        #expect(development?.abbreviatedCommit == "abcdef123")
        #expect(development?.compactRevision == "Rev 123 · abcdef123")
        #expect(RRGGitDescription.parse("v4.23346-123-gabcdef123-suspect")?.compactRevision == nil)
        #expect(RRGGitDescription.parse("0cf15dcf2") == nil)
    }

    @Test func statusSeparatesFreshnessPairingAndProtocol() {
        let current = profile(firmware: "v4.23346-123-gabcdef123",
                              client: "Iceman/master/v4.23346-123-gabcdef123")
        let upstream = RRGGitDescription.parse("v4.23346-123-gabcdef123")
        let exact = "abcdef123" + String(repeating: "0", count: 31)
        let latest = PM5Status.evaluate(profile: current, clientSourceCommit: exact,
                                        latestUpstreamCommit: exact, latestUpstreamDescription: upstream)
        #expect(latest.clientFreshness == .latest)
        #expect(latest.pairing == .unknown)
        #expect(latest.protocolState == .communicating)
        #expect(!latest.approvedUpdateAvailable)
        let mismatch = PM5Status.evaluate(profile: current, clientSourceCommit: exact,
                                          latestUpstreamDescription: upstream, protocolMismatch: true)
        #expect(mismatch.protocolState == .mismatch)
        #expect(mismatch.pairing == .unknown)
        let exactFirmware = profile(firmware: "v4.23346-123-g" + exact,
                                    client: "Iceman/master/v4.23346-123-gabcdef123")
        #expect(PM5Status.evaluate(profile: exactFirmware, clientSourceCommit: exact).pairing == .matched)
        let older = PM5Status.evaluate(profile: profile(firmware: "v4.23346-123-gabcdef123",
                                                        client: "Iceman/master/v4.21611-100-g123456789"),
                                       latestUpstreamDescription: upstream)
        #expect(older.clientFreshness == .older)
        #expect(older.pairing == .firmwareNewer)
        let skewed = PM5Status.evaluate(profile: profile(firmware: "v4.23346-123-gabcdef123",
                                                         client: "Iceman/master/v4.23346-100-g123456789"),
                                        latestUpstreamDescription: upstream)
        #expect(skewed.clientFreshness == .unknown)
        #expect(skewed.pairing == .differentRevision)
        #expect(skewed.protocolState == .communicating)
        let unknown = PM5Status.evaluate(profile: profile(firmware: "v4.23346-123-gabcdef123-suspect",
                                                          client: "Iceman/master/release (git)-suspect"))
        #expect(unknown.clientFreshness == .unknown)
        #expect(unknown.pairing == .unknown)
        #expect(unknown.protocolState == .communicating)
        let dirtySkew = PM5Status.evaluate(profile: profile(firmware: "v4.23346-123-gabcdef123-dirty",
                                                            client: "Iceman/master/v4.21611"))
        #expect(dirtySkew.pairing == .unknown)
        let dirtyClient = PM5Status.evaluate(profile: profile(firmware: "v4.23346",
                                                              client: "Iceman/master/v4.21611-dirty"),
                                             latestUpstreamDescription: upstream)
        #expect(dirtyClient.clientFreshness == .unknown)
    }

    @Test func activityAndLibraryChartsUseOnlyRecordedValues() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let events = [DeviceActivity(id: UUID(), deviceID: "a", kind: .hfScan, date: now),
                      DeviceActivity(id: UUID(), deviceID: "a", kind: .readCard, date: now),
                      DeviceActivity(id: UUID(), deviceID: "b", kind: .lfScan,
                                     date: now.addingTimeInterval(-10 * 86_400))]
        let points = HomeDashboardData.activity(events, selection: .all, now: now)
        #expect(points.filter { $0.count > 0 }.count == 2)
        #expect(points.filter { $0.kind == "LF Scan" }.allSatisfy { $0.count == 0 })
        let cards = [card(name: "A", formFactor: "Fob"), card(name: "B", technology: "", formFactor: nil)]
        #expect(HomeDashboardData.technologies(cards).contains { $0.name == "Unknown" && $0.count == 1 })
        #expect(HomeDashboardData.tagTypes(cards).contains { $0.name == "Unknown" && $0.count == 1 })
        #expect(HomeDashboardData.tagTypes(cards).contains { $0.name == "Fob" && $0.count == 1 })
    }

    @Test func deepCaptureRequiresMatchingReadAndParsesOnlyVerifiedBlocks() throws {
        let scan = ScanResult(frequency: .hf, detection: .detected, technology: "iCLASS / PicoPass",
                              primaryIdentifier: csn, identifierLabel: "CSN", rawOutput: "scan",
                              command: .hfSearch)
        let info = IClassCardInfo(technology: "iCLASS / PicoPass", csn: csn, rawOutput: "read")
        #expect(DeepCaptureAvailability.canCapture(scan: scan, read: info,
                                                    profile: DeviceOperationProfiles.proxmark5))
        let wrong = IClassCardInfo(technology: "iCLASS / PicoPass", csn: "00 00 00 00 00 00 00 00", rawOutput: "read")
        #expect(!DeepCaptureAvailability.canCapture(scan: scan, read: wrong,
                                                     profile: DeviceOperationProfiles.proxmark5))
        #expect(!DeepCaptureAvailability.canCapture(scan: scan, read: info,
                                                     profile: DeviceOperationProfiles.proxmark3Easy))
        let output = """
        [+] --------------------------- Tag memory ----------------------------
        [+]  block#  | data                    | ascii    |lck| info
        [+]   0/0x00 | 70 CF 52 1A FE FF 12 E0 | .R...... |   | CSN
        [+]   6/0x06 | 11 22 33 44 55 66 77 88 | .\"3DUfw. |   | User
        [+] Called with no save option
        """
        let parsed = try #require(IClassDumpParser.parse(output, expectedCSN: csn, family: .proxmark5))
        #expect(parsed.regions.map(\.address) == [0, 6])
        #expect(parsed.coverage == .partial)
        #expect(parsed.authenticated == nil)
        #expect(parsed.rawOutput == output)
        #expect(IClassDumpParser.parse(output, expectedCSN: csn, family: .iCopyX) == nil)
        #expect(IClassDumpParser.parse(output, expectedCSN: "00 00 00 00 00 00 00 00",
                                       family: .proxmark5) == nil)
        #expect(IClassDumpParser.reportedCSN(in: output) == csn)
        #expect(IClassDumpParser.parse("unrelated output", expectedCSN: csn, family: .proxmark5) == nil)
        #expect(CaptureDepth.current(scan: scan, readSucceeded: false, capture: nil) == .identified)
        #expect(CaptureDepth.current(scan: scan, readSucceeded: true, capture: nil) == .read)
        #expect(CaptureDepth.current(scan: scan, readSucceeded: true, capture: parsed) == .deepData)
    }

    @Test func deepEvidencePersistsSeparatelyAndComparesMatchingAddresses() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = card(name: "First")
        let second = card(name: "Second")
        let a = capture(regions: [DeepCaptureRegion(address: 0, bytes: [1,2,3,4,5,6,7,8]),
                                  DeepCaptureRegion(address: 6, bytes: [9,9,9,9,9,9,9,9])])
        let b = capture(regions: [DeepCaptureRegion(address: 0, bytes: [1,2,3,4,5,6,7,8]),
                                  DeepCaptureRegion(address: 6, bytes: [8,8,8,8,8,8,8,8]),
                                  DeepCaptureRegion(address: 7, bytes: [7,7,7,7,7,7,7,7])])
        let store = DeepCaptureStore(libraryRootURL: root)
        #expect(try store.load(for: first).isEmpty)
        try store.save(a, for: first)
        try store.save(b, for: second)
        #expect(try store.load(for: first).first?.rawOutput == a.rawOutput)
        #expect(try store.load(for: second).first?.regions.count == 3)
        let duplicate = capture(regions: [DeepCaptureRegion(address: 0, bytes: [1,2,3,4,5,6,7,8]),
                                          DeepCaptureRegion(address: 0, bytes: [8,7,6,5,4,3,2,1])])
        #expect(throws: Error.self) { try store.save(duplicate, for: first) }
        let result = CardComparisonService.compare(first, second, leftCapture: a, rightCapture: b)
        #expect(result.fields.first { $0.name == "Block 0" }?.assessment == .same)
        #expect(result.fields.first { $0.name == "Block 6" }?.assessment == .different)
        #expect(result.fields.first { $0.name == "Block 7" }?.assessment == .onlySecond)
        #expect(result.coverageSummary?.contains("partial") == true)
        #expect(CardComparisonService.compare(first, second, leftCapture: a).fields
            .first { $0.name == "Block 6" }?.assessment == .onlyFirst)
        #expect(CardComparisonService.compare(first, second, rightCapture: b).fields
            .first { $0.name == "Block 6" }?.assessment == .onlySecond)
        #expect(TechnicalFieldHelp.description(for: "E-purse")?.contains("iCLASS") == true)
    }

    @Test func developmentSourceIsPinnedAndSeparateFromHistoricalRelease() throws {
        let fullCommit = "abcdef123" + String(repeating: "0", count: 31)
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
                                            tag: "v4.23346", revision: fullCommit, platform: "PM5")
        let candidate = try PM5DevelopmentCandidate(source: source,
            description: "v4.23346-123-gabcdef123")
        let target = FirmwareInstallTarget.development(candidate)
        try target.validate()
        #expect(target.set.identifier == "pm5-development-" + fullCommit)
        #expect(target.set.developmentDescription == candidate.description)
        #expect(target.source == source)
        #expect(target.set != FirmwareCatalog.local.historicalRestoreBaseline)
        #expect(FirmwareInstallPresentation.standard(target: target.set).components.map(\.kind) == [.fullimage])
        #expect(LocalFirmwareClientVerifier.matches(
            "Client: Iceman/HEAD/v4.23346-123-gabcdef123 2026-09-30 12:00:00 123456789",
            set: target.set, sourceChecksum: "123456789"))
        #expect(!LocalFirmwareClientVerifier.matches(
            "Client: Iceman/HEAD/v4.23346-124-gabcdef124 2026-09-30 12:00:00 123456789",
            set: target.set, sourceChecksum: "123456789"))
        let otherSource = FirmwareSourceIdentity(repository: source.repository, tag: source.tag,
            revision: "123456789" + String(repeating: "0", count: 31), platform: "PM5")
        #expect(throws: FirmwarePreparationError.unsupportedSource) {
            try PM5DevelopmentCandidate(source: otherSource, description: candidate.description)
        }
        #expect(throws: FirmwareWorkflowError.gateNotSatisfied) {
            try FirmwareInstallTarget.update.validate()
        }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let activation = PM5DevelopmentActivationStore(file: root.appending(path: "active.json"))
        try activation.save(candidate)
        #expect(activation.verifiedRuntime() == nil)
    }
}
