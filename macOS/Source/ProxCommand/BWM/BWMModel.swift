import Foundation

nonisolated enum BWMError: LocalizedError, Equatable {
    case unavailable(String)
    var errorDescription: String? { if case let .unavailable(message) = self { return message }; return nil }
}

nonisolated enum BWMHostSupport: String {
    case unknown = "Unable to determine"
    case missing = "Not present in current PM5 firmware"
    case confirmed = "Confirmed"
}

nonisolated struct BWMStatus: Equatable {
    var hostSupport = BWMHostSupport.unknown
    var firmware: String?
    var fields: [String: String] = [:]
    var rawOutput = ""
    var chargePercent: Int? { fields["Battery SoC"].flatMap { BWMOutputParser.capture(#"^([0-9]{1,3}) %$"#, $0).flatMap(Int.init) } }
    var chargingEnabled: Bool? {
        switch fields["Charge enable"] {
        case "enabled": true
        case "disabled": false
        default: nil
        }
    }
    var supportsCharging: Bool {
        chargingEnabled != nil && fields["Charge current"].flatMap { BWMOutputParser.capture(#"^(\d+) mA$"#, $0) } != nil &&
            fields["Charge voltage"].flatMap { BWMOutputParser.capture(#"^(\d+) mV$"#, $0) } != nil
    }
    var responsive: Bool { firmware != nil }
    var moduleDescription: String {
        if responsive { return "Verified" }
        if rawOutput.isEmpty { return "Not checked" }
        if BWMOutputParser.lines(rawOutput).contains(where: { $0.localizedCaseInsensitiveContains("BWM") && $0.localizedCaseInsensitiveContains("not responding") }) { return "Not responding" }
        return "Unable to determine"
    }
}

nonisolated struct BWMWiFiStatus: Equatable {
    enum State: String { case unknown, disabled, connecting, waitingForDHCP, connected }
    var state = State.unknown
    var ip: String?
    var port: UInt16 = 7777
    var rawOutput = ""
}

nonisolated enum BWMOutputParser {
    static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map {
            $0.replacingOccurrences(of: #"\x1b\[[0-9;]*m"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^\s*\[(?:=|\+|!+|-|#)\]\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
    }

    static func status(_ raw: String) -> BWMStatus {
        var result = BWMStatus(rawOutput: redacted(raw))
        let labels = ["Charger", "Charger MainCtl", "Charger fault", "Charge status", "Input limit", "Charge enable", "Charge current", "Charge voltage", "Battery SoC", "Battery voltage", "Battery current", "Remaining capacity", "Battery drain", "Temp (gauge)", "Full charge cap", "Battery health", "Fuel gauge", "BWM link baud", "BWM fw version", "BWM power save", "BWM BLE", "BWM tracked client"]
        var duplicates: Set<String> = []
        for line in lines(raw) {
            for label in labels {
                let pattern = "^" + NSRegularExpression.escapedPattern(for: label) + #"\.{2,}\s+(.+)$"#
                guard let value = capture(pattern, line) else { continue }
                if result.fields[label] != nil { duplicates.insert(label) }
                result.fields[label] = value
            }
            if line == "firmware built without BWM link support" { result.hostSupport = .missing }
        }
        for label in duplicates { result.fields.removeValue(forKey: label) }
        if let baud = result.fields["BWM link baud"], baud.range(of: #"^\d+ bps$"#, options: .regularExpression) != nil {
            result.hostSupport = .confirmed
        }
        if let firmware = result.fields["BWM fw version"], !firmware.isEmpty, firmware != "?",
           !["unknown", "not available", "not responding", "unavailable", "not checked"].contains(where: { firmware.lowercased().contains($0) }) {
            result.firmware = firmware
        }
        if let soc = result.chargePercent, !(0...100).contains(soc) { result.fields.removeValue(forKey: "Battery SoC") }
        return result
    }

    static func wifi(_ raw: String, port: UInt16) -> BWMWiFiStatus {
        var result = BWMWiFiStatus(port: port, rawOutput: redacted(raw))
        for line in lines(raw) {
            if line.hasPrefix("BWM WiFi disabled") { result.state = .disabled; result.ip = nil }
            if line == "BWM WiFi associated, waiting for a DHCP lease..." { result.state = .waitingForDHCP; result.ip = nil }
            if line.hasPrefix("BWM WiFi connecting") || line.hasPrefix("BWM WiFi reconnecting") { result.state = .connecting; result.ip = nil }
            if let ip = capture(#"^(?:BWM WiFi connected, IP |BWM on WiFi at )([0-9.]+)$"#, line), validIP(ip) {
                result.state = .connected; result.ip = ip
            }
        }
        return result
    }

    static func validIP(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil && String(UInt8($0)!) == $0 }),
              let first = UInt8(parts[0]) else { return false }
        return first > 0 && first < 224 && first != 127 && ip != "255.255.255.255"
    }

    static func capture(_ pattern: String, _ line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }

    static func redacted(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)(passkey\s+)[0-9]{6}"#, with: "$1[hidden]", options: .regularExpression)
    }
}

nonisolated struct BWMWiFiConfiguration {
    let ssid: String
    let password: String
    let port: UInt16
    let hostname: String

    func command() throws -> String {
        guard !ssid.isEmpty, ssid.utf8.count <= 32, password.utf8.count <= 64, port > 0,
              hostname.utf8.count <= 63,
              hostname.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            throw BWMError.unavailable("Check the network name, password, port and hostname.")
        }
        var command = "hw bwm wifi --ssid " + (try BWMCommand.quote(ssid))
        if !password.isEmpty { command += " --pwd " + (try BWMCommand.quote(password)) }
        command += " --port \(port)"
        if !hostname.isEmpty { command += " --hostname " + hostname }
        return command
    }
}

nonisolated enum BWMCommand {
    case identity, status, wifiStatus, wifiStop, bleStatus
    case join(BWMWiFiConfiguration)
    case charging(Bool)
    case capacity(Int), name(String), bleEnabled(Bool), pairing(Bool, String), forgetBonds, powerSave(Bool)
    case upgrade(URL)

    var isSensitive: Bool { switch self { case .join, .pairing: true; default: false } }
    var restartsConnection: Bool { switch self { case .name, .bleEnabled, .pairing, .upgrade, .wifiStop: true; default: false } }
    var requiresHost: Bool { switch self { case .status, .identity, .charging: false; default: true } }
    var isUpgrade: Bool { if case .upgrade = self { true } else { false } }

    func input() throws -> String {
        switch self {
        case .identity: return "hw version"
        case .status: return "hw status"
        case .wifiStatus: return "hw bwm wifi status"
        case .wifiStop: return "hw bwm wifi stop"
        case .bleStatus: return "hw bwm ble status"
        case .join(let config): return try config.command()
        case .charging(let enabled): return "hw bwm charge " + (enabled ? "on" : "off")
        case .capacity(let value):
            guard (1...32000).contains(value) else { throw BWMError.unavailable("Enter the battery’s actual capacity in mAh.") }
            return "hw bwm setcap --cap \(value)"
        case .name(let value):
            guard !value.isEmpty, value.utf8.count <= 31 else { throw BWMError.unavailable("Use a name of 1–31 bytes.") }
            return "hw bwm name --set " + (try Self.quote(value))
        case .bleEnabled(let enabled): return "hw bwm ble " + (enabled ? "on" : "off")
        case .pairing(let enabled, let passkey):
            guard !enabled || (passkey.count == 6 && passkey.allSatisfy({ $0.isASCII && $0.isNumber })) else {
                throw BWMError.unavailable("Enter a six-digit pairing passkey.")
            }
            return "hw bwm ble pairing " + (enabled ? "on -k " + passkey : "off")
        case .forgetBonds: return "hw bwm ble forget --all"
        case .powerSave(let enabled): return "hw bwm powersave " + (enabled ? "on" : "off")
        case .upgrade(let url): return "hw bwm upgrade -f " + (try Self.quote(url.path))
        }
    }

    static func quote(_ value: String) throws -> String {
        guard value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !value.contains(where: { "\"\\;|&`$".contains($0) }) else {
            throw BWMError.unavailable("This value contains characters the client cannot safely accept.")
        }
        return "\"" + value + "\""
    }
}

nonisolated enum BWMTransportPolicy {
    static func permits(_ command: String) -> Bool {
        let parts = command.lowercased().split(whereSeparator: \.isWhitespace)
        if parts.starts(with: ["lf", "cotag", "reader"]) { return false }
        if parts.starts(with: ["lf", "read"]) || parts.starts(with: ["lf", "sniff"]) {
            return !parts.contains("-r") && !parts.contains("--realtime")
        }
        return true
    }

    static func protectedInput(_ command: String) -> Bool {
        let lower = command.lowercased()
        let tokens = lower.split(whereSeparator: { $0.isWhitespace || ";|&".contains($0) }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        for index in tokens.indices where tokens[index] == "bwm" || tokens[index] == "bw" {
            guard index + 1 < tokens.count else { continue }
            let action = tokens[index + 1]
            if !action.isEmpty && "upgrade".hasPrefix(action) { return true }
            if action == "ble" && tokens.dropFirst(index + 2).contains(where: { !$0.isEmpty && "pairing".hasPrefix($0) }) { return true }
            if action == "wifi" && tokens.dropFirst(index + 2).contains(where: { $0.hasPrefix("--p") && $0 != "--port" }) { return true }
        }
        return false
    }
}

extension BWMOutputParser {
    nonisolated static func safeProvisioningLine(_ line: String) -> String {
        let text = lines(line).first ?? ""
        if let ip = capture(#"^(?:BWM WiFi connected, IP |BWM on WiFi at )([0-9.]+)$"#, text), validIP(ip) { return "BWM on WiFi at " + ip }
        let safe = ["BWM WiFi associated, waiting for a DHCP lease...", "BWM WiFi connecting...", "BWM WiFi reconnecting...", "BWM WiFi disabled (back to BLE-only)"]
        if safe.contains(text) { return text }
        if text.hasPrefix("pairing required; the BLE stack is restarting") { return "Pairing configured. Reconnect to verify." }
        if text.hasPrefix("pairing not required; the BLE stack is restarting") { return "Pairing disabled. Reconnect to verify." }
        return ""
    }
}
