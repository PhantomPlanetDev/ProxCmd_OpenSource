import Observation

@MainActor
@Observable
final class IClassReadState {
    private(set) var result: IClassCardInfo?
    private(set) var output = ""
    private(set) var message: String?
    private(set) var expectedCSN: String?

    func allow(_ scan: ScanResult?) {
        expectedCSN = scan?.detection == .detected && scan?.technology == "iCLASS / PicoPass" ? scan?.primaryIdentifier : nil
    }

    func begin() {
        result = nil
        output = ""
        message = "Reading card…"
    }

    func append(_ text: String) { output += text }

    func complete() {
        result = IClassInfoParser.parse(output)
        if let csn = result?.csn {
            message = csn == expectedCSN ? nil : "Card changed. Run HF Scan again."
            if csn != expectedCSN { expectedCSN = nil }
        } else {
            message = "Card information could not be identified. Review raw output."
        }
    }

    func interrupt() {
        message = "Read interrupted. Raw output retained."
        expectedCSN = nil
    }

    func invalidate() { expectedCSN = nil }

    func reset() {
        result = nil
        output = ""
        message = nil
        expectedCSN = nil
    }
}
