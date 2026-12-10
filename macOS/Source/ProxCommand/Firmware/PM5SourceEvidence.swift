import Foundation

nonisolated enum PM5SourceEvidence {
    static func verify(in directory: URL) throws {
        let sample = directory.appending(path: "Makefile.platform.sample")
        let hardware = directory.appending(path: "common_arm/Makefile.hal")
        guard let sampleText = try? String(contentsOf: sample, encoding: .utf8),
              let hardwareText = try? String(contentsOf: hardware, encoding: .utf8),
              isSupported(sample: sampleText, hardware: hardwareText) else {
            throw FirmwarePreparationError.unsupportedSource
        }
    }

    static func isSupported(sample: String, hardware: String) -> Bool {
        sample.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces) == "#PLATFORM=PM5" }) &&
        hardware.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces) == "else ifeq ($(PLATFORM),PM5)" }) &&
        hardware.contains("-DPM5 -DCHIP_AT32F435_37")
    }
}
