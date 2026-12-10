import Foundation

struct FirmwareProcessResult: Equatable {
    let exitCode: Int32
    let output: String
}

protocol FirmwareProcessRunning {
    func run(executable: URL, arguments: [String], directory: URL) async throws -> FirmwareProcessResult
}

struct LocalFirmwareProcessRunner: FirmwareProcessRunning {
    func run(executable: URL, arguments: [String], directory: URL) async throws -> FirmwareProcessResult {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.standardOutput = output
            process.standardError = output
            try process.run()
            try? output.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return FirmwareProcessResult(exitCode: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
        }.value
    }
}

protocol FirmwareBootloaderProbing {
    func verify(client: URL, endpoint: ConnectionEndpoint) async throws -> String
}

protocol FirmwarePayloadVerifying {
    func verify(_ runtime: ActivatedFirmwareRuntime, set: FirmwareCompatibilitySet) throws
}

struct ApprovedFirmwarePayloadVerifier: FirmwarePayloadVerifying {
    func verify(_ runtime: ActivatedFirmwareRuntime, set: FirmwareCompatibilitySet) throws {
        try runtime.verify(set: set)
        guard set.release.targetHardware == .proxmark5,
              runtime.runtime.manifest.source.platform == "PM5",
              let image = runtime.runtime.manifest.components.first(where: { $0.component == .fullimage }),
              image.relativePath == "firmware/fullimage.elf" else {
            throw FirmwarePreparationError.invalidFullimage
        }
        let bytes = try Data(contentsOf: runtime.runtime.fullimageURL, options: .mappedIfSafe)
        guard bytes.count >= 20,
              Array(bytes.prefix(6)) == [0x7f, 0x45, 0x4c, 0x46, 0x01, 0x01],
              bytes[16] == 0x02, bytes[17] == 0x00,
              bytes[18] == 0x28, bytes[19] == 0x00 else {
            throw FirmwarePreparationError.invalidFullimage
        }
    }
}

struct FirmwareFlashInvocation: Equatable {
    let executable: URL
    let arguments: [String]
    let directory: URL
}

struct FirmwareExecutor {
    let runner: any FirmwareProcessRunning
    let clientVerifier: any FirmwareClientVerifying
    let payloadVerifier: any FirmwarePayloadVerifying

    init(runner: any FirmwareProcessRunning, clientVerifier: any FirmwareClientVerifying,
         payloadVerifier: any FirmwarePayloadVerifying = ApprovedFirmwarePayloadVerifier()) {
        self.runner = runner
        self.clientVerifier = clientVerifier
        self.payloadVerifier = payloadVerifier
    }

    func invocation(for gate: FirmwareUpdateGate) throws -> FirmwareFlashInvocation {
        try payloadVerifier.verify(gate.activeRuntime, set: gate.set)
        try gate.validate()
        try clientVerifier.verify(gate.activeRuntime.runtime, set: gate.set)
        guard let image = gate.activeRuntime.runtime.manifest.components.first(where: { $0.component == .fullimage }),
              image.relativePath == "firmware/fullimage.elf" else {
            throw FirmwareWorkflowError.gateNotSatisfied
        }
        let runtime = gate.activeRuntime.runtime
        let imageURL = runtime.directory.appending(path: image.relativePath)
        return FirmwareFlashInvocation(
            executable: runtime.clientURL,
            arguments: [gate.bootloader.endpoint.address, "--flash", "--image", imageURL.path],
            directory: runtime.clientURL.deletingLastPathComponent()
        )
    }

    func flash(recheck: () throws -> FirmwareUpdateGate) async throws -> FirmwareProcessResult {
        let gate = try recheck()
        let command = try invocation(for: gate)
        return try await runner.run(executable: command.executable, arguments: command.arguments, directory: command.directory)
    }
}
