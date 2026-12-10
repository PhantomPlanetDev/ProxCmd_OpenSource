import Foundation
import Network
import Testing
@testable import ProxCommand

struct BWMTransportTests {
    @Test func handshakeRequiresDiscoveryPropertiesAndNotifications() throws {
        var state = BWMBLEHandshake()
        try state.search(available: true, authorized: true)
        #expect(state.phase == .searching)
        state.connect(); try state.connected()
        try state.discovered(service: "AE86", characteristic: "AE88", notify: true, write: false, withoutResponse: true)
        #expect(state.phase == .subscribing)
        try state.notified(true)
        #expect(state.phase == .ready)
        state.disconnect(); #expect(state.phase == .disconnected)
        state.connect(); try state.connected()
        try state.discovered(service: "AE86", characteristic: "AE88", notify: true, write: true, withoutResponse: false)
        try state.notified(true)
        #expect(state.phase == .ready)
    }

    @Test(arguments: [0, 1, 2, 3]) func handshakeRejectsIncorrectGATT(_ mismatch: Int) throws {
        var state = BWMBLEHandshake(); state.connect(); try state.connected()
        #expect(throws: BWMError.self) {
            try state.discovered(service: mismatch == 0 ? "FFFF" : "AE86", characteristic: mismatch == 1 ? "FFFF" : "AE88",
                notify: mismatch != 2, write: false, withoutResponse: mismatch != 3)
        }
        #expect(state.phase != .ready)
    }

    @Test func handshakeHandlesPermissionsPowerCancellationAndNotificationFailure() throws {
        var state = BWMBLEHandshake()
        #expect(throws: BWMError.self) { try state.search(available: false, authorized: true) }
        #expect(throws: BWMError.self) { try state.search(available: true, authorized: false) }
        state.connect(); state.disconnect(cancelled: true)
        #expect(state.phase == .cancelled)
        state.connect(); try state.connected()
        try state.discovered(service: "AE86", characteristic: "AE88", notify: true, write: true, withoutResponse: false)
        #expect(throws: BWMError.self) { try state.notified(false) }
        #expect(state.phase == .failed)
    }

    @Test func chunksFragmentedBytesInOrderAndHonorsBackpressure() throws {
        let bytes = Data((0..<65536).map { UInt8($0 % 256) })
        var queue = BWMByteQueue()
        for start in stride(from: 0, to: bytes.count, by: 137) {
            try queue.append(bytes[start..<min(start + 137, bytes.count)])
        }
        #expect(queue.next(maximum: 182, ready: false) == nil)
        #expect(queue.bytes.count == bytes.count)
        var received = Data()
        while let chunk = queue.next(maximum: 182, ready: true) {
            #expect(chunk.count <= 182); received.append(chunk)
        }
        #expect(received == bytes)
        try queue.append(Data([1, 2])); queue.clear()
        #expect(queue.bytes.isEmpty)
        var small = BWMByteQueue(limit: 3)
        try small.append(Data([1, 2, 3]))
        #expect(throws: BWMError.self) { try small.append(Data([4])) }
        #expect(small.bytes == Data([1, 2, 3]))
    }

    @Test @MainActor func routesUseSameClientProtocolAndKeepUSBAddressUntouched() {
        #expect(ConnectionEndpoint(transport: .usb, address: "/dev/cu.test").processAddress == "/dev/cu.test")
        #expect(ConnectionEndpoint(transport: .wifi, address: "192.168.1.2:7777").processAddress == "tcp:192.168.1.2:7777")
        #expect(ConnectionEndpoint(transport: .ble, address: UUID().uuidString, clientAddress: "tcp:127.0.0.1:50000").processAddress == "tcp:127.0.0.1:50000")
    }

    @Test @MainActor func loopbackPreservesLargeBidirectionalTrafficAndRejectsSecondSession() async throws {
        let bridge = BWMLoopbackBridge()
        defer { bridge.stop() }
        var received = Data()
        bridge.onBytes = { data in received.append(data); try bridge.acceptPeripheralBytes(data) }
        let port = try await bridge.start()
        #expect(port > 0)
        let client = BWMTestTCP(port: port)
        defer { client.connection.cancel() }
        try await client.connect()
        let payload = Data((0..<131072).map { UInt8($0 % 251) })
        try await client.send(payload)
        let reply = try await client.read(count: payload.count)
        #expect(reply == payload)
        #expect(received == payload)
        let other = BWMTestTCP(port: port)
        defer { other.connection.cancel() }
        try await other.connect()
        let closed = try await other.read(count: 1)
        #expect(closed.isEmpty)
        bridge.stop()
    }

    @Test @MainActor func bridgeStopAndRestartDoNotReplayOldBytes() async throws {
        let bridge = BWMLoopbackBridge()
        let first = try await bridge.start()
        try bridge.acceptPeripheralBytes(Data([7, 8, 9]))
        bridge.stop()
        let second = try await bridge.start()
        #expect(first > 0 && second > 0)
        defer { bridge.stop() }
        let client = BWMTestTCP(port: second)
        defer { client.connection.cancel() }
        try await client.connect()
        try bridge.acceptPeripheralBytes(Data([4]))
        let data = try await client.read(count: 1)
        #expect(data == Data([4]))
    }
}

@MainActor
private final class BWMTestTCP {
    let connection: NWConnection
    init(port: UInt16) { connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp) }
    func connect() async throws {
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { [connection] state in
                switch state {
                case .ready: connection.stateUpdateHandler = nil; pending.resume()
                case .failed(let error): connection.stateUpdateHandler = nil; pending.resume(throwing: error)
                default: break
                }
            }
            connection.start(queue: .main)
        }
    }
    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { pending.resume(throwing: error) } else { pending.resume() }
            })
        }
    }
    func read(count: Int) async throws -> Data {
        var result = Data()
        while result.count < count {
            let chunk: Data = try await withCheckedThrowingContinuation { pending in
                connection.receive(minimumIncompleteLength: 1, maximumLength: count - result.count) { data, _, complete, error in
                    if let data, !data.isEmpty { pending.resume(returning: data) }
                    else if complete { pending.resume(returning: Data()) }
                    else { pending.resume(throwing: error ?? BWMError.unavailable("No TCP response")) }
                }
            }
            if chunk.isEmpty { break }; result.append(chunk)
        }
        return result
    }
}
