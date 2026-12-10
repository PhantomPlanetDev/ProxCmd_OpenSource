import Foundation

nonisolated struct BWMByteQueue {
    private(set) var bytes = Data()
    let limit: Int
    init(limit: Int = 4 * 1024 * 1024) { self.limit = limit }
    mutating func append(_ data: Data) throws {
        guard data.count <= limit - bytes.count else { throw BWMError.unavailable("Wireless link is not keeping up. Reconnect the PM5.") }
        bytes.append(data)
    }
    mutating func next(maximum: Int, ready: Bool) -> Data? {
        guard ready, maximum > 0, !bytes.isEmpty else { return nil }
        let part = Data(bytes.prefix(maximum))
        bytes.removeFirst(part.count)
        return part
    }
    mutating func clear() { bytes.removeAll(keepingCapacity: false) }
}

nonisolated enum BWMGATT {
    static let service = "AE86"
    static let characteristic = "AE88"
    static func validate(service: String, characteristic: String, notify: Bool, write: Bool, writeWithoutResponse: Bool) throws {
        guard service.uppercased() == self.service, characteristic.uppercased() == self.characteristic,
              notify, write || writeWithoutResponse else {
            throw BWMError.unavailable("This peripheral does not provide the official PM5 BWM data service.")
        }
    }
}

nonisolated struct BWMBLEHandshake {
    enum Phase: Equatable { case idle, searching, connecting, discovering, subscribing, ready, disconnected, failed, cancelled }
    private(set) var phase = Phase.idle
    mutating func search(available: Bool, authorized: Bool) throws {
        guard available, authorized else { phase = .failed; throw BWMError.unavailable("Bluetooth unavailable or permission denied.") }
        phase = .searching
    }
    mutating func connect() { phase = .connecting }
    mutating func connected() throws {
        guard phase == .connecting else { throw BWMError.unavailable("Unexpected Bluetooth connection.") }
        phase = .discovering
    }
    mutating func discovered(service: String, characteristic: String, notify: Bool, write: Bool, withoutResponse: Bool) throws {
        guard phase == .discovering else { throw BWMError.unavailable("Unexpected Bluetooth services.") }
        do { try BWMGATT.validate(service: service, characteristic: characteristic, notify: notify, write: write, writeWithoutResponse: withoutResponse) }
        catch { phase = .failed; throw error }
        phase = .subscribing
    }
    mutating func notified(_ enabled: Bool) throws {
        guard phase == .subscribing, enabled else { phase = .failed; throw BWMError.unavailable("Bluetooth notifications failed.") }
        phase = .ready
    }
    mutating func disconnect(cancelled: Bool = false) { phase = cancelled ? .cancelled : .disconnected }
}
