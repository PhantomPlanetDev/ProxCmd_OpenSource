import Foundation
import IOKit

struct FirmwareUSBDevice: Equatable {
    let serialNumber: String
    let locationID: UInt32
    let vendorID: Int
    let productID: Int
    let addresses: [String]

    func contains(_ address: String) -> Bool { addresses.contains(address) }

    var preferredAddress: String? { SerialPorts.preferredAddress(in: addresses) }
}

protocol FirmwareUSBDiscovering {
    func devices() -> [FirmwareUSBDevice]
}

struct MacFirmwareUSBDiscovery: FirmwareUSBDiscovering {
    func devices() -> [FirmwareUSBDevice] {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOSerialBSDClient"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var entries: [(String, String, UInt32, Int, Int)] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let callout = stringProperty("IOCalloutDevice", on: service),
                  SerialPorts.available(in: [URL(fileURLWithPath: callout).lastPathComponent]).contains(callout) else { continue }
            var parent: io_registry_entry_t = service
            var serial: String?
            var location: UInt32?
            var vendor: Int?
            var product: Int?
            for _ in 0..<12 {
                var next: io_registry_entry_t = 0
                guard IORegistryEntryGetParentEntry(parent, kIOServicePlane, &next) == KERN_SUCCESS else { break }
                if parent != service { IOObjectRelease(parent) }
                parent = next
                serial = serial ?? stringProperty("USB Serial Number", on: parent)
                location = location ?? numberProperty("locationID", on: parent).map(UInt32.init)
                vendor = vendor ?? numberProperty("idVendor", on: parent)
                product = product ?? numberProperty("idProduct", on: parent)
                if serial != nil && location != nil && vendor != nil && product != nil { break }
            }
            if parent != service { IOObjectRelease(parent) }
            guard let serial, let location, let vendor, let product,
                  serial.hasPrefix("iceman__"), serial.count == 24,
                  serial.dropFirst(8).allSatisfy(\.isHexDigit) else { continue }
            entries.append((callout, serial, location, vendor, product))
            if let dialin = stringProperty("IODialinDevice", on: service) { entries.append((dialin, serial, location, vendor, product)) }
        }
        let grouped = Dictionary(grouping: entries) { "\($0.1)|\($0.2)|\($0.3)|\($0.4)" }
        return grouped.values.compactMap { group in
            guard let first = group.first else { return nil }
            let aliases = Array(Set(group.map(\.0))).sorted()
            return FirmwareUSBDevice(serialNumber: first.1, locationID: first.2, vendorID: first.3, productID: first.4, addresses: aliases)
        }.sorted { $0.serialNumber < $1.serialNumber }
    }

    private func stringProperty(_ name: String, on service: io_registry_entry_t) -> String? {
        IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }

    private func numberProperty(_ name: String, on service: io_registry_entry_t) -> Int? {
        (IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
    }
}

enum FirmwareUSBMatch: Equatable {
    case disconnected
    case ambiguous
    case wrongDevice
    case matched(FirmwareUSBDevice)
}

enum FirmwareUSBMatcher {
    static func match(original: FirmwareUSBDevice, current: [FirmwareUSBDevice]) -> FirmwareUSBMatch {
        guard !current.isEmpty else { return .disconnected }
        let candidates = current.filter {
            $0.serialNumber == original.serialNumber &&
            $0.locationID == original.locationID &&
            $0.vendorID == original.vendorID &&
            $0.productID == original.productID
        }
        if candidates.count == 1 { return .matched(candidates[0]) }
        if candidates.count > 1 { return .ambiguous }
        return current.count > 1 ? .ambiguous : .wrongDevice
    }
}
