import Foundation

enum ConnectionTransport: String, CaseIterable {
    case usb = "USB"
    case ble = "BLE"
    case wifi = "WI-FI"
    case simulated = "SIMULATED"
}

struct ConnectionEndpoint: Equatable, Hashable {
    let transport: ConnectionTransport
    let address: String
    var clientAddress: String? = nil

    static func validNetworkHost(_ host: String) -> Bool {
        if BWMOutputParser.validIP(host) { return true }
        guard host.count <= 253, host.contains("."), host.contains(where: \.isLetter) else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" &&
            $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    var isValidClientEndpoint: Bool {
        switch transport {
        case .usb: return true
        case .wifi:
            let parts = address.split(separator: ":", omittingEmptySubsequences: false)
            return parts.count == 2 && Self.validNetworkHost(String(parts[0])) && UInt16(parts[1]).map { $0 > 0 } == true
        case .ble:
            guard UUID(uuidString: address) != nil, let clientAddress,
                  clientAddress.hasPrefix("tcp:127.0.0.1:") else { return false }
            return UInt16(clientAddress.dropFirst("tcp:127.0.0.1:".count)).map { $0 > 0 } == true
        case .simulated: return false
        }
    }

    var processAddress: String {
        switch transport {
        case .usb: address
        case .wifi: "tcp:" + address
        case .ble: clientAddress ?? ""
        case .simulated: address
        }
    }
}
