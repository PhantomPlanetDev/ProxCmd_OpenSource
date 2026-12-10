import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct HomeIdentityPassTests {
    @Test func bundledClientIdentityIsVerifiedAndSeparateFromSourceRevision() throws {
        let executable = try #require(ClientLocation.bundledURL)
        let identity = try #require(PackagedClientIdentity.load(executable: executable))
        #expect(identity.version == "v4.23346")
        #expect(identity.release == "Frosty Lemon")
        #expect(identity.capabilitiesVersion == 11)
        #expect(identity.compactName == "Frosty Lemon · v4.23346 · r11")
        #expect(identity.sourceRevision == "dc0110c29d320e04b37ea436ee2924901407ae72")
        #expect(identity.shortSourceRevision == "dc0110c29")
        #expect(identity.matches(runtimeVersion: "Iceman/HEAD/v4.23346"))
        #expect(!identity.matches(runtimeVersion: "Iceman/HEAD/v4.21611"))
        #expect(!identity.matches(runtimeVersion: nil))
    }

    @Test func changedBinaryCannotBorrowPackagedIdentity() throws {
        let executable = try #require(ClientLocation.bundledURL)
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".bundle")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(at: temporary.appending(path: "Contents/MacOS"),
                                                withIntermediateDirectories: true)
        let metadata = try Data(contentsOf: bundle.appending(path: "Contents/Info.plist"))
        try metadata.write(to: temporary.appending(path: "Contents/Info.plist"))
        let fake = temporary.appending(path: "Contents/MacOS/proxmark3")
        try Data("changed executable".utf8).write(to: fake)
        #expect(PackagedClientIdentity.load(executable: fake) == nil)
    }

    @Test func connectedSessionChecksRuntimeClientAgainstPackagedBinary() throws {
        let executable = try #require(ClientLocation.bundledURL)
        let fixtureURL = try #require(Bundle(for: HomeIdentityFixtureBundle.self)
            .url(forResource: "pm5-hw-version-live", withExtension: "txt"))
        let oldClientOutput = try String(contentsOf: fixtureURL, encoding: .utf8)
        let currentClientOutput = oldClientOutput.replacingOccurrences(
            of: "Iceman/master/release (git)-suspect  0cf15dcf2",
            with: "Iceman/HEAD/v4.23346  9ce8a4b6c")
        let transport = HomeIdentityTransport()
        let connection = ConnectionModel(transport: transport, clientURL: executable,
                                         initialRoute: .proxmark5, automaticallyConnect: false)
        #expect(connection.clientIdentityDisplay == "Frosty Lemon · v4.23346 · r11")
        connection.connect()
        transport.complete(currentClientOutput)
        #expect(connection.status == .connected)
        #expect(!connection.clientIdentityMismatch)
        #expect(connection.verifiedPackagedClient?.capabilitiesVersion == 11)
        connection.disconnect()
        connection.connect()
        transport.complete(oldClientOutput)
        #expect(connection.status == .connected)
        #expect(connection.clientIdentityMismatch)
        #expect(connection.clientIdentityDisplay == "Client identity mismatch")
        #expect(connection.verifiedPackagedClient == nil)
    }

    @Test func activitySeriesUsesOnlyRetainedEventsAndSelectedRange() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let events = [
            DeviceActivity(id: UUID(), deviceID: "pm5", kind: .connected, date: now,
                           deviceFamily: .proxmark5),
            DeviceActivity(id: UUID(), deviceID: "pm5", kind: .hfScan, date: now,
                           deviceFamily: .proxmark5),
            DeviceActivity(id: UUID(), deviceID: "icopy", kind: .readCard,
                           date: now.addingTimeInterval(-20 * 86_400), deviceFamily: .iCopyX)
        ]
        let seven = HomeDashboardData.dailyActivity(events, selection: .all, days: 7, now: now)
        #expect(seven.count == 7)
        #expect(seven.reduce(0) { $0 + $1.count } == 2)
        let thirty = HomeDashboardData.dailyActivity(events, selection: .all, days: 30, now: now)
        #expect(thirty.count == 30)
        #expect(thirty.reduce(0) { $0 + $1.count } == 3)
        let pm5 = HomeDashboardData.dailyActivity(events, selection: .family(.proxmark5), days: 30, now: now)
        #expect(pm5.reduce(0) { $0 + $1.count } == 2)
        #expect(HomeDashboardData.dailyActivity([], selection: .all, days: 7, now: now)
            .allSatisfy { $0.count == 0 })
    }
}

private final class HomeIdentityFixtureBundle {}

@MainActor
private final class HomeIdentityTransport: DeviceTransport {
    var onOutput: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?
    var onCommandCompleted: (() -> Void)?
    var onFailure: ((String) -> Void)?
    private let endpoint = ConnectionEndpoint(transport: .usb, address: "/dev/cu.usbmodem-fixture")

    func availableEndpoints() -> [ConnectionEndpoint] { [endpoint] }
    func connect(executable: URL, endpoint: ConnectionEndpoint) throws {}
    func send(_ command: DeviceCommand) throws {}
    func disconnect() {}
    func complete(_ output: String) {
        onOutput?(Data(output.utf8))
        onCommandCompleted?()
    }
}
