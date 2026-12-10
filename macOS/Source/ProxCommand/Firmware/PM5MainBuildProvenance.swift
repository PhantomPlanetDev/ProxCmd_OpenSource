import CryptoKit
import Foundation

struct PM5MainBuildProvenance: Codable, Equatable {
    let repository: String
    let sourceRevision: String
    let matchingClientRevision: String
    let target: String
    let channel: String
    let bwmSupport: Bool
    let configuration: [String]
    let fullimageSHA256: String
    let unstrippedSHA256: String
    let compiledCodeSHA256: String
    let verifiedSymbols: [String]

    static let requiredBWMSymbols = ["bwm_read_ng", "bwm_print_battery_status", "bwm_charger_set_charge"]

    static func configuration(bwm: Bool) -> [String] {
        ["PLATFORM=PM5", bwm ? "PLATFORM_EXTRAS=BWM" : "PLATFORM_EXTRAS="]
    }

    static func verifiedSymbols(in output: String, bwm: Bool) throws -> [String] {
        let symbols = Set(output.split(separator: "\n").compactMap { line -> String? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 3, fields[0].allSatisfy(\.isHexDigit), fields[1] == "T" else { return nil }
            return String(fields[2])
        })
        let found = requiredBWMSymbols.filter { symbols.contains($0) }
        guard !bwm || found.count == requiredBWMSymbols.count else { throw FirmwarePreparationError.invalidFullimage }
        guard bwm || !symbols.contains("bwm_read_ng") else { throw FirmwarePreparationError.invalidFullimage }
        return found
    }

    static func capture(source: RetrievedFirmwareSource, set: FirmwareCompatibilitySet,
                        compiler: URL, fullimage: URL) throws -> Self {
        guard !set.bwmHostBuild || PM5SourceBuildMetadata.read(at: source.directory).supportsBWM else {
            throw FirmwarePreparationError.unsupportedSource
        }
        let nm = compiler.deletingLastPathComponent().appending(path: "arm-none-eabi-nm")
        let unstripped = source.directory.appending(path: "armsrc/obj/fullimage.stage1.elf")
        let output = try FirmwareBuildProcess.output(nm.path, ["--defined-only", "--extern-only", unstripped.path], in: source.directory)
        let evidence = source.directory.deletingLastPathComponent().appending(path: "code-evidence-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: evidence) }
        let objcopy = compiler.deletingLastPathComponent().appending(path: "arm-none-eabi-objcopy")
        let before = evidence.appending(path: "unstripped.text")
        let after = evidence.appending(path: "fullimage.text")
        for (input, destination) in [(unstripped, before), (fullimage, after)] {
            try FirmwareBuildProcess.run(objcopy.path, ["-O", "binary", "--only-section=.text", input.path, destination.path], in: source.directory)
        }
        let codeHash = try verifyCompiledCode(unstripped: Data(contentsOf: before), fullimage: Data(contentsOf: after))
        return Self(repository: source.identity.repository, sourceRevision: source.identity.revision,
            matchingClientRevision: source.identity.revision, target: "PM5", channel: "Development",
            bwmSupport: set.bwmHostBuild, configuration: configuration(bwm: set.bwmHostBuild),
            fullimageSHA256: try LocalFirmwareManifest.sha256(of: fullimage),
            unstrippedSHA256: try LocalFirmwareManifest.sha256(of: unstripped), compiledCodeSHA256: codeHash,
            verifiedSymbols: try verifiedSymbols(in: output, bwm: set.bwmHostBuild))
    }

    static func verifyCompiledCode(unstripped: Data, fullimage: Data) throws -> String {
        guard !unstripped.isEmpty, unstripped == fullimage else { throw FirmwarePreparationError.invalidFullimage }
        return SHA256.hash(data: fullimage).map { String(format: "%02x", $0) }.joined()
    }

    func verify(source: FirmwareSourceIdentity, set: FirmwareCompatibilitySet, fullimageHash: String?) throws {
        guard repository == source.repository, sourceRevision == source.revision,
              matchingClientRevision == source.revision, target == "PM5", channel == "Development",
              bwmSupport == set.bwmHostBuild, configuration == Self.configuration(bwm: set.bwmHostBuild),
              fullimageSHA256 == fullimageHash,
              [unstrippedSHA256, compiledCodeSHA256].allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }),
              !bwmSupport || Set(verifiedSymbols) == Set(Self.requiredBWMSymbols),
              bwmSupport || !verifiedSymbols.contains("bwm_read_ng") else {
            throw FirmwarePreparationError.invalidFullimage
        }
    }
}
