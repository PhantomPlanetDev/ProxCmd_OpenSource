import Observation

@MainActor
@Observable
final class BasicReadState {
    private(set) var result: BasicCardInfo?
    private(set) var output = ""
    private(set) var message: String?

    func begin() {
        result = nil
        output = ""
        message = "Reading card…"
    }

    func append(_ text: String) { output += text }

    func complete(command: DeviceCommand, scan: ScanResult?) -> Bool {
        guard let parsed = BasicCardInfoParser.parse(output, command: command) else {
            message = "Card information could not be identified. Review raw output."
            return false
        }
        result = parsed
        guard scan?.detection == .detected,
              scan?.frequency == parsed.frequency,
              scan?.technology == parsed.technology,
              scan?.primaryIdentifier == parsed.identifier else {
            message = "Card changed. Run Scan again."
            return false
        }
        message = nil
        return true
    }

    func interrupt() { message = "Read interrupted. Raw output retained." }

    func reset() {
        result = nil
        output = ""
        message = nil
    }
}
