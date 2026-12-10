import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct IClassImageTests {
    private let csn = "70 CF 52 1A FE FF 12 E0"

    private var bytes: Data {
        var data = Data(repeating: 0xFF, count: 256)
        data.replaceSubrange(0..<8, with: IClassImage.hexBytes(csn)!)
        data[8] = 0x12
        data[12] = 0x10
        data[13] = 0x10
        data.replaceSubrange(24..<40, with: Array(1...16))
        return data
    }

    private func output(for data: Data) -> String {
        var lines = ["[=] Tag memory", "[=] block#  | data | ascii |"]
        for offset in stride(from: 0, to: data.count, by: 8) {
            let address = offset / 8
            let block = data[offset..<(offset + 8)]
            let hex = block.map { String(format: "%02X", $0) }.joined(separator: " ")
            lines.append(String(format: "[=] %d/0x%02X | ", address, address) + hex + " | ........ |")
        }
        lines.append("[+] saving dump file - \(data.count / 8) blocks read")
        return lines.joined(separator: "\n") + "\n"
    }

    @Test func completeImageRequiresMatchingCSNLayoutAndAuthenticationData() throws {
        #expect(try IClassImage(data: bytes, expectedCSN: csn).csn == csn)
        #expect(throws: IClassImageError.self) { try IClassImage(data: bytes.prefix(128), expectedCSN: csn) }
        #expect(throws: IClassImageError.self) { try IClassImage(data: bytes, expectedCSN: "00 00 00 00 00 00 00 00") }
        var noKey = bytes
        noKey.replaceSubrange(24..<32, with: [UInt8](repeating: 0xFF, count: 8))
        #expect(throws: IClassImageError.self) { try IClassImage(data: noKey, expectedCSN: csn) }
        var larger = bytes
        larger[13] = 0x80
        #expect(throws: IClassImageError.self) { try IClassImage(data: larger, expectedCSN: csn) }
    }

    @Test func importsOriginalIcemanJSONWithoutDecryptionOrPadding() throws {
        var blocks = [String: String]()
        for index in 0..<32 {
            let block = bytes[(index * 8)..<(index * 8 + 8)]
            blocks[String(index)] = block.map { String(format: "%02X", $0) }.joined()
        }
        let data = try JSONSerialization.data(withJSONObject: ["FileType": "iclass", "blocks": blocks])
        #expect(try IClassImage.importData(data, expectedCSN: csn).data == bytes)
        var missing = blocks
        missing.removeValue(forKey: "9")
        let partial = try JSONSerialization.data(withJSONObject: ["FileType": "iclass", "blocks": missing])
        #expect(throws: IClassImageError.self) { try IClassImage.importData(partial, expectedCSN: csn) }
    }

    @Test func dumpPreservesBytesAndNeverCallsPartialCoverageComplete() throws {
        let raw = output(for: bytes)
        let capture = try #require(IClassDumpParser.parse(raw, expectedCSN: csn, family: .proxmark5, imageData: bytes))
        #expect(capture.imageData == bytes)
        #expect(capture.rawOutput == raw)
        #expect(capture.regions.count == 32)
        #expect(capture.coverage == .complete)
        #expect(IClassDumpParser.parse(raw, expectedCSN: csn, family: .proxmark5)?.coverage == .partial)
        #expect(IClassDumpParser.parse(raw + "Reading AA2 failed. dumping AA1 data to file", expectedCSN: csn,
                                      family: .proxmark5, imageData: bytes)?.coverage == .partial)
        #expect(IClassDumpParser.parse(output(for: bytes.prefix(128)), expectedCSN: csn,
                                      family: .proxmark5, imageData: bytes.prefix(128))?.coverage == .partial)
        var changed = bytes
        changed[0] = 0
        #expect(IClassDumpParser.parse(raw, expectedCSN: csn, family: .proxmark5, imageData: changed)?.imageData == nil)
        #expect(IClassDumpParser.parse(output(for: changed), expectedCSN: csn,
                                      family: .proxmark5, imageData: changed) == nil)
    }

    @Test func captureUsesOnlyReportedKeysAndOneReadCommand() throws {
        let info = IClassCardInfo(csn: csn, reportedAA1Key: "0102030405060708",
                                 reportedAA2Key: "1112131415161718", rawOutput: "fixture")
        let command = try IClassCaptureCommand(information: info, directory: URL(fileURLWithPath: "/tmp/capture-test"))
        #expect(command.clientCommand == "hf iclass dump -f \"/tmp/capture-test/capture\" -k 0102030405060708 --credit 1112131415161718")
        #expect(command.imageURL.path == "/tmp/capture-test/capture.bin")
        #expect(!command.clientCommand.contains("decrypt"))
        #expect(!command.clientCommand.contains("--force"))
        let noKeys = try IClassCaptureCommand(information: IClassCardInfo(rawOutput: "fixture"),
                                             directory: URL(fileURLWithPath: "/tmp/capture-test"))
        #expect(!noKeys.clientCommand.contains("--credit"))
        let input = ClientProcess.commandInput(command.clientCommand, marker: "fixture", inlineCompletion: true)
        #expect(input.filter { $0 == "\n" }.count == 1)
        #expect(throws: CocoaError.self) {
            try IClassCaptureCommand(information: IClassCardInfo(reportedAA2Key: "hidden", rawOutput: "fixture"),
                                     directory: URL(fileURLWithPath: "/tmp/capture-test"))
        }
    }

    @Test func emulationLoadsBeforeStartingAndStopsThroughSharedClient() throws {
        let session = try IClassEmulationSession(image: IClassImage(data: bytes, expectedCSN: csn))
        #expect(session.initialInput.hasPrefix("hf iclass eload -f "))
        #expect(!session.initialInput.contains("sim -t"))
        #expect(session.consume("[+] uploaded 256 bytes to emulator memory") == nil)
        let start = session.consume("[=] remark: " + session.marker)
        guard case .send(let input) = start else { Issue.record("Simulation was not dispatched"); return }
        #expect(input.hasPrefix("hf iclass sim -t 3;rem "))
        #expect(session.consume("[=] Starting iCLASS simulation") == nil)
        #expect(session.consume("[=] remark: " + session.marker) == .started)
        #expect(try session.stopInput()?.hasPrefix("hw break;rem ") == true)
        #expect(session.consume("[=] remark: " + session.marker) == .completed)
    }

    @Test func stoppingDuringImageLoadDoesNotStartSimulation() throws {
        let session = try IClassEmulationSession(image: IClassImage(data: bytes, expectedCSN: csn))
        #expect(try session.stopInput() == nil)
        _ = session.consume("[+] uploaded 256 bytes to emulator memory")
        #expect(session.consume("[=] remark: " + session.marker) == .completed)
    }

    @Test func failedLoadNeverStartsStaleEmulatorMemory() throws {
        let session = try IClassEmulationSession(image: IClassImage(data: bytes, expectedCSN: csn))
        _ = session.consume("[!!] failed to load file")
        guard case .failed = session.consume("[=] remark: " + session.marker) else {
            Issue.record("Failed image load was accepted"); return
        }
        #expect(throws: CocoaError.self) { try session.stopInput() }
    }

    @Test func savedCommandsBrowseAllHelpWithoutRunningOrDuplicating() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "commands.json")
        let catalog = try #require(IcemanCommandMetadata.bundled())
        let store = TerminalSnippetStore(fileURL: file)
        try store.add(command: "hf iclass dump", metadata: catalog)
        try store.add(command: "hf iclass dump", metadata: catalog)
        #expect(store.snippets.count == 1)
        #expect(catalog.entry(for: store.snippets[0].command)?.description == "Reads accessible iCLASS card data and saves a dump.")
        #expect(catalog.entry(for: "hf iclass madeup") == nil)
        #expect(throws: TerminalSnippetError.self) { try store.add(command: "", metadata: catalog) }
        let reopened = TerminalSnippetStore(fileURL: file)
        #expect(reopened.snippets == store.snippets)
        try reopened.remove(reopened.snippets[0].id)
        #expect(TerminalSnippetStore(fileURL: file).snippets.isEmpty)
    }

    @Test func savedCaptureSurvivesReopenAndOldRecordsStayReadable() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let card = SavedCard(id: UUID(), name: "Fixture", identity: PhysicalCardIdentity(
            technology: "iCLASS / PicoPass", frequency: .hf, identifier: csn),
            scanRawOutput: "scan", readRawOutput: "read", createdAt: .now, lastSeenAt: .now)
        let store = CardLibraryStore(rootURL: root)
        try store.save(card)
        let capture = try #require(IClassDumpParser.parse(output(for: bytes), expectedCSN: csn,
                                                          family: .proxmark5, imageData: bytes))
        try DeepCaptureStore(libraryRootURL: root).save(capture, for: card)
        let library = CardLibrary(store: store)
        #expect(library.emulationImage(for: card)?.data == bytes)
        #expect(try DeepCaptureStore(libraryRootURL: root).load(for: card).first?.imageData == bytes)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: card.id.uuidString + "/deep-data/" + capture.id.uuidString + "/dump.bin").path))
        var legacy = capture
        legacy.imageData = nil
        let encoded = try JSONEncoder().encode(legacy)
        #expect(try JSONDecoder().decode(DeepCapture.self, from: encoded).imageData == nil)
    }
}
