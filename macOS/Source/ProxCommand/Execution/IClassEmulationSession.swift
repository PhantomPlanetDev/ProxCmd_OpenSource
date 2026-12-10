import Foundation

final class IClassEmulationSession {
    enum Event: Equatable {
        case send(String), started, completed, failed(String)
    }
    private enum Stage { case loading, starting, active, stopping, finished }
    private var stage = Stage.loading
    private var evidence = ""
    private var stopRequested = false
    private(set) var marker = "ProxCommand_" + UUID().uuidString
    private let directory: URL
    let initialInput: String

    init(image: IClassImage) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "ProxCommand-Emulate-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appending(path: "image.bin")
        do { try image.data.write(to: file, options: .atomic) }
        catch { try? FileManager.default.removeItem(at: directory); throw error }
        initialInput = ClientProcess.commandInput("hf iclass eload -f \"" + file.path + "\"",
                                                  marker: marker, inlineCompletion: true)
    }

    func consume(_ line: String) -> Event? {
        guard stage != .active, stage != .finished else { return nil }
        guard line.contains("remark: " + marker) else {
            if !line.contains(marker) { evidence += line + "\n" }
            return nil
        }
        guard !evidence.contains("[!!]"), !evidence.contains("[!]"),
              !evidence.localizedCaseInsensitiveContains("failed"),
              !evidence.localizedCaseInsensitiveContains("error") else {
            stage = .finished
            return .failed("The client could not confirm iCLASS emulation. See raw output.")
        }
        switch stage {
        case .loading:
            if stopRequested { stage = .finished; return .completed }
            guard evidence.contains("uploaded 256 bytes to emulator memory") else {
                stage = .finished
                return .failed("The complete iCLASS image was not loaded. Emulation was not started.")
            }
            stage = .starting
            return .send(next("hf iclass sim -t 3"))
        case .starting:
            guard evidence.contains("Starting iCLASS simulation") else {
                stage = .finished
                return .failed("The client did not accept iCLASS emulation.")
            }
            if stopRequested { stage = .stopping; return .send(next("hw break")) }
            stage = .active
            return .started
        case .stopping:
            stage = .finished
            return .completed
        case .active, .finished: return nil
        }
    }

    func stopInput() throws -> String? {
        if stage == .loading || stage == .starting { stopRequested = true; return nil }
        guard stage == .active else { throw CocoaError(.featureUnsupported) }
        stage = .stopping
        return next("hw break")
    }

    private func next(_ command: String) -> String {
        evidence = ""
        marker = "ProxCommand_" + UUID().uuidString
        return ClientProcess.commandInput(command, marker: marker, inlineCompletion: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}
