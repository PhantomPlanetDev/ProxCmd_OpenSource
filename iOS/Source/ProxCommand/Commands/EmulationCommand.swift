import Foundation

enum EmulationCommandError: LocalizedError {
    case unsupportedIdentity

    var errorDescription: String? { "This saved item cannot be emulated." }
}

struct EmulationCommand: Equatable {
    enum Kind: Equatable { case em410x, hidProx, iclass }
    let kind: Kind
    let identifier: String
    let clock: Int?
    var image: IClassImage? = nil

    init(identifier: String, clock: String? = nil) throws {
        guard identifier.count == 10,
              identifier.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw EmulationCommandError.unsupportedIdentity
        }
        self.identifier = identifier.uppercased()
        kind = .em410x
        switch clock {
        case nil, "RF/64": self.clock = nil
        case "RF/32": self.clock = 32
        default: throw EmulationCommandError.unsupportedIdentity
        }
    }

    init(hidRaw: String) throws {
        guard hidRaw.count == 24,
              hidRaw.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              hidRaw.contains(where: { $0 != "0" }) else {
            throw EmulationCommandError.unsupportedIdentity
        }
        kind = .hidProx
        identifier = hidRaw.uppercased()
        clock = nil
    }

    init(image: IClassImage) {
        kind = .iclass
        identifier = image.csn
        clock = nil
        self.image = image
    }

    var requiredCapability: DeviceCapability {
        switch kind {
        case .em410x: .em410xEmulation
        case .hidProx: .hidProxEmulation
        case .iclass: .iclassEmulation
        }
    }

    var clientCommand: String {
        switch kind {
        case .em410x: "lf em 410x sim --id " + identifier + (clock.map { " --clk \($0)" } ?? "")
        case .hidProx: "lf hid sim -r " + identifier
        case .iclass: "hf iclass sim -t 3"
        }
    }
}
