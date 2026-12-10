import Foundation

enum DeviceProfileParser {
    static func parse(_ rawOutput: String, endpoint: ConnectionEndpoint,
                      expectedFamily: PhysicalDeviceFamily? = nil) -> DeviceProfile? {
        let lines = rawOutput.components(separatedBy: .newlines)
        if lines.filter({ $0.trimmingCharacters(in: .whitespaces).hasPrefix("OS......... ") }).count > 1 {
            return nil
        }
        let osBuild = value(after: "OS.........", in: lines)
        let firmware = osBuild.flatMap { parseIcemanBuild($0) }

        let platformIsPM5 = lines.contains { $0.trimmingCharacters(in: .whitespaces) == "[ Proxmark5 ]" }
        let platformIsPM3 = lines.contains { $0.trimmingCharacters(in: .whitespaces) == "[ Proxmark3 ]" }
        let modelMarker = value(after: "Firmware..................", in: lines)
        let microcontroller = value(after: "--= uC:", in: lines)
        let isProxmark5 = platformIsPM5 && modelMarker == "PM5" && microcontroller == "AT32F437"
        let isProxmark3Family = platformIsPM3 && modelMarker?.hasPrefix("PM3 ") == true &&
            microcontroller?.hasPrefix("AT91SAM7S") == true
        let externalFlash = value(after: "External flash............", in: lines)
        let flash = value(after: "--= Nonvolatile Program Memory Size:", in: lines) ??
            value(after: "--= Embedded flash memory", in: lines)
        let uniqueIdentifier = value(after: "--= Processor Unique ID:", in: lines)
        let bootromBuild = value(after: "Bootrom....", in: lines).flatMap(parseIcemanBuild)
        let compiler = value(after: "Compiler...", in: lines)
        let clientVersion = clientBuild(in: lines)
        let iCopyFPGA = iCopyXFPGA(in: lines)
        let standardPM3FPGA = pm3FPGA(in: lines)
        let isICopyXFlash = expectedFamily == .iCopyX && platformIsPM3 &&
            modelMarker == "PM3 GENERIC" && microcontroller == "AT91SAM7S512 Rev A" &&
            flash?.hasPrefix("512K bytes") == true && externalFlash == "present" &&
            iCopyFPGA != nil && firmware?.version.hasPrefix("v4.23346") == true &&
            clientVersion?.contains("/v4.23346") == true
        let isSupportedPM3 = expectedFamily == .proxmark3 && isProxmark3Family &&
            microcontroller?.hasPrefix("AT91SAM7S512") == true &&
            flash?.range(of: #"^512\s*(KB|Kb|kB)(\b|\s|$)"#, options: .regularExpression) != nil &&
            standardPM3FPGA != nil && iCopyFPGA == nil && firmware?.version.hasPrefix("v4.23346") == true &&
            clientVersion?.contains("/v4.23346") == true
        if expectedFamily == .proxmark5 && !isProxmark5 { return nil }
        if expectedFamily == .proxmark3 && !isSupportedPM3 { return nil }
        if expectedFamily == .iCopyX && !isICopyXFlash { return nil }
        if !isProxmark5 && firmware == nil { return nil }

        var hardware = DeviceHardwareIdentity(
            family: isICopyXFlash ? .iCopyX : (isProxmark5 || isSupportedPM3 ? .proxmark : .compatible),
            model: isICopyXFlash ? "iCopy-X" : (isProxmark5 ? "Proxmark5" : (isSupportedPM3 ? "Proxmark3" : (isProxmark3Family ? "Proxmark3 family" : nil))),
            variant: isICopyXFlash ? "Flash" : (isProxmark5 ? "PM5" : nil),
            microcontroller: microcontroller,
            fpga: isSupportedPM3 ? standardPM3FPGA : iCopyFPGA,
            flash: flash,
            externalFlash: externalFlash
        )
        hardware.reportedFirmwareModel = modelMarker
        if isICopyXFlash || isSupportedPM3 { hardware.identificationEvidence = .verifiedHardwareVariant }
        if let uniqueIdentifier, uniqueIdentifier.range(of: #"^0x[0-9A-Fa-f]{24}$"#, options: .regularExpression) != nil {
            hardware.uniqueIdentifier = uniqueIdentifier.uppercased()
        }
        var capabilities: Set<DeviceCapability> = []
        if isProxmark5 { capabilities.formUnion([.scan, .cardInformation, .em410xEmulation, .hidProxEmulation, .iclassEmulation, .iclassKeyCheck, .firmwareManagement]) }
        if isProxmark5 && externalFlash == "present" { capabilities.insert(.deviceStorage) }
        if isICopyXFlash || isSupportedPM3 {
            capabilities.formUnion([.scan, .cardInformation, .em410xEmulation, .hidProxEmulation, .iclassEmulation, .iclassKeyCheck])
        }
        if endpoint.transport == .simulated && isProxmark5 {
            capabilities = [.scan, .cardInformation]
        }

        var firmwareIdentity = DeviceFirmwareIdentity(
            name: firmware == nil ? "Unknown" : "Iceman",
            version: firmware?.version ?? "Unknown",
            branch: firmware?.branch ?? "Unknown",
            revision: nil,
            buildDate: firmware?.buildDate,
            bootromVersion: bootromBuild?.version,
            osVersion: firmware?.version ?? "Unknown",
            compiler: compiler,
            clientVersion: clientVersion
        )
        firmwareIdentity.rawBuildString = osBuild

        return DeviceProfile(
            hardware: hardware,
            firmware: firmwareIdentity,
            connection: DeviceConnectionIdentity(
                transport: endpoint.transport,
                endpoint: endpoint.address,
                state: .connected
            ),
            capabilities: capabilities
        )
    }

    private static func iCopyXFPGA(in lines: [String]) -> String? {
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[ FPGA ]" }),
              let end = lines[(start + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[ Hardware ]" }),
              start < end else { return nil }
        let matches = lines[(start + 1)..<end]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("fpga_icopyx_hf.ncd image ") }
        return matches.count == 1 ? "fpga_icopyx_hf.ncd" : nil
    }

    private static func pm3FPGA(in lines: [String]) -> String? {
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[ FPGA ]" }),
              let end = lines[(start + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[ Hardware ]" }),
              start < end else { return nil }
        let matches = lines[(start + 1)..<end]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("fpga_pm3_hf.ncd image ") }
        return matches.count == 1 ? "fpga_pm3_hf.ncd" : nil
    }

    private static func value(after label: String, in lines: [String]) -> String? {
        let matches = lines.compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(label) else { return nil }
            let remainder = trimmed.dropFirst(label.count)
            guard remainder.first?.isWhitespace == true else { return nil }
            let value = remainder.trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        guard matches.count == 1 else { return nil }
        return matches[0]
    }

    private static func clientBuild(in lines: [String]) -> String? {
        guard let clientStart = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[ Client ]" }),
              let modelStart = lines[(clientStart + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[ Model ]" }) else { return nil }
        let matches = lines[(clientStart + 1)..<modelStart]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("Iceman/") }
        guard matches.count == 1 else { return nil }
        return matches[0].split(whereSeparator: \.isWhitespace).first.map(String.init)
    }

    nonisolated private static func parseIcemanBuild(_ value: String) -> Build? {
        let parts = value.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let identity = parts.first,
              identity.hasPrefix("Iceman/"),
              identity.split(separator: "/").count == 3 else { return nil }
        let identityParts = identity.split(separator: "/").map(String.init)
        let version = identityParts[2]
        guard !version.isEmpty else { return nil }
        let buildDate = parts.count >= 3 ? parts[1] + " " + parts[2] : nil
        return Build(branch: identityParts[1], version: version, buildDate: buildDate)
    }

    nonisolated private struct Build {
        let branch: String
        let version: String
        let buildDate: String?
    }
}
