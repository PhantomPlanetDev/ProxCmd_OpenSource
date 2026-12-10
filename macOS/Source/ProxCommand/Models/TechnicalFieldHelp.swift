import Foundation

enum TechnicalFieldHelp {
    static func description(for field: String) -> String? {
        switch field {
        case "Auto-connect (USB)": "Automatically connects to a compatible USB reader when one is detected. With more than one reader, connects to one first; you can switch readers using Port. Bluetooth and Wi-Fi do not connect automatically."
        case "Pause Charging on USB": "Stops battery charging while a PM5 is connected to ProxCmd_ by USB. The PM5 continues running from USB power."
        case "Tag Type": "The physical form assigned to the record, such as a card, fob, or tag."
        case "Technology": "The RFID or NFC technology identified from the credential, such as iCLASS/PicoPass or MIFARE."
        case "Frequency": "The radio-frequency family used by the credential: high frequency (HF) or low frequency (LF)."
        case "Chipset": "The RFID chip family identified by the reader."
        case "Physical Identifier": "An identifier read directly from the chip, such as a UID or card serial number (CSN)."
        case "Format": "The access-control credential format used to interpret the encoded credential bits."
        case "Facility Code": "The site or facility identifier encoded in a supported access-control credential."
        case "Card Number": "The individual card identifier encoded in a supported access-control credential."
        case "Raw Credential": "The credential bitstream as captured before it is interpreted as a named card format."
        case "Candidates": "Credential formats that can validly interpret the captured bitstream."
        case "Page 0": "T55x7 Page 0 contains the tag's primary configuration and user-data blocks."
        case "Page 1": "T55x7 Page 1 contains additional chip information, including traceability data on supported T55x7 devices."
        case "Selected Dump Bytes": "The SHA-256 fingerprint of the selected saved dump file, calculated from its exact file contents."
        case "Card Type": "The specific iCLASS/PicoPass card or chip subtype reported by the reader."
        case "Memory": "The card's memory capacity and application-area layout."
        case "Application": "The iCLASS/PicoPass operating mode that indicates whether the card is still being personalized or is in normal application mode."
        case "Security": "The iCLASS/PicoPass security state that describes how access to the current card data is controlled."
        case "PM5 Classification": "The Proxmark client's classification of the detected credential family, such as iCLASS Legacy."
        case "Configuration": "The card's raw configuration data, which defines chip options such as memory, paging, and access behavior."
        case "E-purse": "iCLASS/PicoPass block 2, which supplies challenge and counter data used during card authentication."
        case "Issuer Area": "The issuer-defined iCLASS/PicoPass application area used to store application-specific data."
        case "Kd / Debit Key": "The iCLASS AA1 debit/application key slot used for authentication and protected application access."
        case "Kc / Credit Key": "The iCLASS AA2 credit key slot used for authentication and protected credit/application operations."
        case "ATQA": "The initial ISO 14443-A response used during card discovery and anti-collision."
        case "SAK": "The ISO 14443-A Select Acknowledge response that describes capabilities of the selected card."
        case "Clock": "The signal timing or carrier-clock rate used when decoding the RFID transmission."
        case "Modulation": "The method the tag uses to alter the RF carrier to encode data, such as ASK, FSK, or PSK."
        case "Bit Rate": "The rate at which encoded RFID bits are transmitted over the radio signal."
        case "Selected Dump": "The saved card-memory dump file currently selected, including its filename and size."
        default:
            field.hasPrefix("Block ") ?
                "An eight-byte iCLASS/PicoPass memory block. The block's purpose depends on its address." : nil
        }
    }
}
