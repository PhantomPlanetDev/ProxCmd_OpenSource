import Foundation
import Network

@MainActor
final class BWMLoopbackBridge {
    var onBytes: ((Data) throws -> Void)?
    var onFailure: ((String) -> Void)?
    private var listener: NWListener?
    private var client: NWConnection?
    private var started: CheckedContinuation<UInt16, Error>?
    private var incoming = BWMByteQueue()
    private var sending = false
    private var generation = UUID()

    func start() async throws -> UInt16 {
        stop()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let token = generation
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                started = continuation
                listener.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port?.rawValue else { self.failed(); return }
                            let pending = self.started; self.started = nil; pending?.resume(returning: port)
                        case .failed: self.failed()
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token, self.client == nil else { connection.cancel(); return }
                        self.client = connection
                        connection.stateUpdateHandler = { [weak self] state in
                            Task { @MainActor [weak self] in
                                guard let self, self.generation == token else { return }
                                switch state {
                                case .ready: self.receive(connection, token: token); self.drain()
                                case .failed, .cancelled: self.failed()
                                default: break
                                }
                            }
                        }
                        connection.start(queue: .main)
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: { Task { @MainActor [weak self] in self?.stop() } }
    }

    func acceptPeripheralBytes(_ data: Data) throws {
        try incoming.append(data)
        drain()
    }

    private func drain() {
        guard let client, !sending, let data = incoming.next(maximum: 65536, ready: true) else { return }
        sending = true
        let token = generation
        client.send(content: data, completion: .contentProcessed { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.sending = false
                if error != nil { self.failed() } else { self.drain() }
            }
        })
    }

    private func receive(_ client: NWConnection, token: UUID) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                do {
                    if let data, !data.isEmpty { try self.onBytes?(data) }
                    if complete || error != nil { self.failed() }
                    else { self.receive(client, token: token) }
                } catch { self.failed() }
            }
        }
    }

    private func failed() {
        let pending = started
        started = nil
        stop()
        pending?.resume(throwing: BWMError.unavailable("The local Bluetooth bridge closed."))
        onFailure?("The local Bluetooth bridge closed.")
    }

    func stop() {
        generation = UUID()
        let pending = started
        started = nil
        pending?.resume(throwing: CancellationError())
        listener?.cancel(); listener = nil
        client?.cancel(); client = nil
        incoming.clear(); sending = false
    }
}
