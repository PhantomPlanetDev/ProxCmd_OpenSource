import Foundation
import Testing
@testable import ProxCommand

struct ProxCommandTests {
    @Test func preservesSplitUnicodeAndLines() {
        var parser = DeviceOutputParser()
        let bytes = Array("PM5 → ready\r\nlast".utf8)
        #expect(parser.append(Data(bytes.prefix(5))).isEmpty)
        #expect(parser.append(Data(bytes.dropFirst(5))) == ["PM5 → ready"])
        #expect(parser.finish() == "last")
        #expect(parser.finish().isEmpty)
    }

    @Test func separatesProgressUpdatesAndSplitCRLF() {
        var parser = DeviceOutputParser()
        #expect(parser.append(Data("Searching A\rSearching B\r".utf8)) == ["Searching A"])
        #expect(parser.append(Data("\nDone\n".utf8)) == ["Searching B", "Done"])
    }

    @Test @MainActor func rejectsMissingClient() {
        let model = ConnectionModel(clientURL: URL(fileURLWithPath: "/nonexistent/ProxCommand-client"), automaticallyConnect: false)
        model.connect()
        #expect(model.status == .failed)
        #expect(model.readOnlyMode)
        #expect(model.errorMessage != nil)
    }

    @Test @MainActor func reportsProcessExit() async throws {
        let client = ClientProcess()
        var exitCode: Int32?
        client.onExit = { exitCode = $0 }
        try client.connect(executable: URL(fileURLWithPath: "/usr/bin/false"), endpoint: ConnectionEndpoint(transport: .usb, address: "/dev/nonexistent"))
        for _ in 0..<100 {
            if exitCode != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(exitCode == 1)
        client.disconnect()
        #expect(throws: (any Error).self) { try client.send(.version) }
    }
}
