import Foundation

enum SerialPorts {
    static func available() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return available(in: names)
    }

    static func available(in names: [String]) -> [String] {
        let ports = names
            .filter { $0.hasPrefix("cu.usb") || $0.hasPrefix("tty.usb") }
            .map { "/dev/" + $0 }
            .sorted { first, second in
                let firstIdentifier = deviceIdentifier(for: first)
                let secondIdentifier = deviceIdentifier(for: second)
                if firstIdentifier == secondIdentifier {
                    return isCallout(first) && !isCallout(second)
                }
                return firstIdentifier.localizedStandardCompare(secondIdentifier) == .orderedAscending
            }
        var seen = Set<String>()
        return ports.filter { seen.insert(deviceIdentifier(for: $0)).inserted }
    }

    static func logicalEndpoints(_ endpoints: [ConnectionEndpoint]) -> [ConnectionEndpoint] {
        var seen = Set<String>()
        return endpoints.sorted { first, second in
            if first.transport == .usb && second.transport == .usb &&
                deviceIdentifier(for: first.address) == deviceIdentifier(for: second.address) {
                return first.address.hasPrefix("/dev/cu.") && !second.address.hasPrefix("/dev/cu.")
            }
            return first.address.localizedStandardCompare(second.address) == .orderedAscending
        }.filter { endpoint in
            let key = endpoint.transport.rawValue + ":" +
                (endpoint.transport == .usb ? deviceIdentifier(for: endpoint.address) : endpoint.address)
            return seen.insert(key).inserted
        }
    }

    static func deviceIdentifier(for path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if name.hasPrefix("cu.") { return String(name.dropFirst(3)) }
        if name.hasPrefix("tty.") { return String(name.dropFirst(4)) }
        return name
    }

    static func preferredAddress(in addresses: [String]) -> String? {
        addresses.first { $0.hasPrefix("/dev/cu.") } ?? addresses.first
    }

    private static func isCallout(_ path: String) -> Bool {
        URL(fileURLWithPath: path).lastPathComponent.hasPrefix("cu.")
    }
}
