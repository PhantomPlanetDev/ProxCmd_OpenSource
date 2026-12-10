import Observation

@MainActor
@Observable
final class HIDProxReadState {
    private(set) var result: HIDProxCardInfo?
    private(set) var message: String?
    private(set) var isReading = false

    func begin() {
        result = nil
        message = nil
        isReading = true
    }

    func complete(_ result: HIDProxCardInfo) {
        self.result = result
        message = nil
        isReading = false
    }

    func fail(_ message: String) {
        result = nil
        self.message = message
        isReading = false
    }

    func reset() {
        result = nil
        message = nil
        isReading = false
    }
}
