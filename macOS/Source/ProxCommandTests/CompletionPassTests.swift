import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct CompletionPassTests {
    @Test func allSidebarAndCompareHelpEntriesHaveApprovedCopy() {
        #expect(AppSection.allCases.count == 13)
        #expect(AppSection(rawValue: "advanced") == nil)
        #expect(AppSection.allCases.allSatisfy { !$0.helpText.isEmpty })
        #expect(AppSection.scan.helpText == "Scan searches for and identifies nearby HF cards and LF tags.")
        #expect(AppSection.terminal.helpText == "The direct Iceman command-line interface for the connected reader.")
        let fields = ["Tag Type", "Technology", "Frequency", "Chipset", "Physical Identifier",
                      "Format", "Facility Code", "Card Number", "Raw Credential", "Candidates",
                      "Page 0", "Page 1", "Selected Dump Bytes", "Block 7", "Card Type",
                      "Memory", "Application", "Security", "PM5 Classification",
                      "Configuration", "E-purse", "Issuer Area", "Kd / Debit Key",
                      "Kc / Credit Key", "ATQA", "SAK", "Clock", "Modulation",
                      "Bit Rate", "Selected Dump"]
        #expect(fields.count == 30)
        #expect(fields.allSatisfy { TechnicalFieldHelp.description(for: $0)?.isEmpty == false })
        #expect(TechnicalFieldHelp.description(for: "E-purse") ==
                "iCLASS/PicoPass block 2, which supplies challenge and counter data used during card authentication.")
        #expect(TechnicalFieldHelp.description(for: "Page 0") != TechnicalFieldHelp.description(for: "Page 1"))
        #expect(TechnicalFieldHelp.description(for: "ATQA") != TechnicalFieldHelp.description(for: "SAK"))
        #expect(TechnicalFieldHelp.description(for: "Unknown") == nil)
    }

    @Test func developmentDiscoveryReturnsFromBackgroundAndPropagatesFailures() async throws {
        let source = FirmwareSourceIdentity.supported
        let candidate = try PM5DevelopmentCandidate(source: source,
                                                      description: "v4.23346-1-g" + String(source.revision.prefix(9)))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let successful = PM5DevelopmentDiscovery(cacheRoot: root) { _ in
            guard !Thread.isMainThread else { throw FirmwarePreparationError.buildFailed }
            return candidate
        }
        #expect(try await successful.refresh() == candidate)
        let failing = PM5DevelopmentDiscovery(cacheRoot: root) { _ in
            throw FirmwarePreparationError.sourceUnavailable
        }
        await #expect(throws: FirmwarePreparationError.sourceUnavailable) {
            try await failing.refresh()
        }
    }

    @Test func developmentDiscoveryCancellationPropagatesToDetachedWorker() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let discovery = PM5DevelopmentDiscovery(cacheRoot: root) { _ in
            Thread.sleep(forTimeInterval: 0.1)
            try Task<Never, Never>.checkCancellation()
            throw FirmwarePreparationError.sourceUnavailable
        }
        let task = Task { try await discovery.refresh() }
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test func backgroundProcessStopsWhenDevelopmentDiscoveryIsCancelled() async throws {
        let root = FileManager.default.temporaryDirectory
        let (started, signal) = AsyncStream<Void>.makeStream()
        let discovery = PM5DevelopmentDiscovery(cacheRoot: root) { directory in
            signal.yield(())
            _ = try FirmwareBuildProcess.output("/bin/sleep", ["5"], in: directory)
            throw FirmwarePreparationError.sourceUnavailable
        }
        let task = Task { try await discovery.refresh() }
        let cancellation = Task.detached {
            var iterator = started.makeAsyncIterator()
            _ = await iterator.next()
            task.cancel()
        }
        defer { signal.finish(); cancellation.cancel() }
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test func developmentCacheRejectsMissingAndMalformedSourceMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = FirmwareSourceIdentity.supported
        #expect(throws: FirmwarePreparationError.sourceRevisionMismatch) {
            try PM5DevelopmentDiscovery.verifyCache(at: root, source: source)
        }
        try Data("invalid".utf8).write(to: root.appending(path: "source-identity.json"))
        #expect(throws: FirmwarePreparationError.sourceRevisionMismatch) {
            try PM5DevelopmentDiscovery.verifyCache(at: root, source: source)
        }
    }

    @Test func developmentCacheVerifiesLocalGitAndRejectsMissingSource() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "common_arm"),
                                                withIntermediateDirectories: true)
        try Data("#PLATFORM=PM5\n".utf8).write(to: root.appending(path: "Makefile.platform.sample"))
        try Data("else ifeq ($(PLATFORM),PM5)\n-DPM5 -DCHIP_AT32F435_37\n".utf8)
            .write(to: root.appending(path: "common_arm/Makefile.hal"))
        try FirmwareBuildProcess.run("/usr/bin/git", ["init", "-q"], in: root)
        try FirmwareBuildProcess.run("/usr/bin/git", ["add", "."], in: root)
        try FirmwareBuildProcess.run("/usr/bin/git",
                                     ["-c", "user.name=ProxCmd Fixture",
                                      "-c", "user.email=fixture@example.invalid",
                                      "-c", "commit.gpgsign=false", "commit", "-q", "-m", "fixture"], in: root)
        try FirmwareBuildProcess.run("/usr/bin/git",
                                     ["remote", "add", "origin", FirmwareSourceIdentity.supported.repository], in: root)
        let revision = try FirmwareBuildProcess.output("/usr/bin/git", ["rev-parse", "HEAD"], in: root)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source = FirmwareSourceIdentity(repository: FirmwareSourceIdentity.supported.repository,
                                            tag: "v4.23346", revision: revision, platform: "PM5")
        try JSONEncoder().encode(source).write(to: root.appending(path: "source-identity.json"))
        try PM5DevelopmentDiscovery.verifyCache(at: root, source: source)
        try FileManager.default.removeItem(at: root.appending(path: "common_arm/Makefile.hal"))
        #expect(throws: FirmwarePreparationError.sourceRevisionMismatch) {
            try PM5DevelopmentDiscovery.verifyCache(at: root, source: source)
        }
    }
}
