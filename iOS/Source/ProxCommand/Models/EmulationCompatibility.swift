import Foundation

enum EmulationCompatibility {
    static func command(for card: SavedCard, image: IClassImage? = nil) -> EmulationCommand? {
        if card.identity.frequency == .hf, card.identity.technology == "iCLASS / PicoPass",
           let image, image.csn == card.identity.identifier {
            return EmulationCommand(image: image)
        }
        if card.identity.frequency == .lf, card.identity.technology == "T5577",
           let read = card.hidReadInformation, read.technology == "HID Prox",
           read.physicalTrace == card.identity.identifier {
            return try? EmulationCommand(hidRaw: read.observedCredential)
        }
        guard card.identity.frequency == .lf,
              card.identity.technology == "EM410x",
              let read = card.basicReadInformation,
              read.technology == "EM410x",
              read.frequency == .lf,
              read.clock == "RF/32" || read.clock == "RF/64",
              read.identifier.uppercased() == card.identity.identifier.uppercased() else { return nil }
        return try? EmulationCommand(identifier: card.identity.identifier, clock: read.clock)
    }

    static func reason(for card: SavedCard, image: IClassImage? = nil) -> String? {
        if command(for: card, image: image) != nil { return nil }
        switch card.identity.technology {
        case "EM410x":
            return "A verified EM410x read and identifier are required."
        case "iCLASS / PicoPass":
            return "A complete compatible card image and required key data are not saved. CSN alone is insufficient."
        case "HID Prox", "T5577":
            return "A verified HID credential payload is required."
        case "ISO 14443-A":
            return "The exact emulation tag type and complete card data are not saved."
        default:
            return "This credential type is not supported for emulation."
        }
    }
}
