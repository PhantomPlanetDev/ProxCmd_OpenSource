import Foundation

enum FirmwareSetupGuide {
    static let revision = "63063bd030ae0e9cd196068bdf884d4225577fb1"
    static let pm5Path = "doc/md/PM5_Start_Here/Getting_Started_With_PM5.md"
    static let pm3Path = "doc/md/Use_of_Proxmark/0_Compilation-Instructions.md"

    static func officialURL(for target: FirmwareManagerTarget) -> URL {
        source(for: target).url
    }

    static func source(for target: FirmwareManagerTarget) -> FirmwareInstructionSource {
        if target == .icopy { return FirmwareInstructionCatalog.icopy.sources[0] }
        return FirmwareInstructionSource(repository: "RfidResearchGroup/proxmark3",
            path: target == .pm5 ? pm5Path : pm3Path, revision: revision,
            title: target == .pm5 ? "Proxmark5 First-Time Setup" : "Proxmark3 Compilation and Installation",
            reviewed: "2026-10-02")
    }

    static func fpgaPurpose(for target: FirmwareManagerTarget) -> String {
        switch target {
        case .pm5: "Gowin configuration is stored separately in FPGA flash. Main Firmware does not include it."
        case .pm3, .pm3Easy: "The matching FPGA bitstream is included in Main Firmware/fullimage; it is not a separate routine update."
        case .icopy: "Managed by the device-specific iCopy-X package. Do not use the PM5 FPGA procedure."
        }
    }

    static func sequence(for target: FirmwareManagerTarget) -> [String] {
        switch target {
        case .pm5:
            ["Prepare the matching Client, PM5 Bootrom and Main Firmware from the same exact source revision.",
             "Install Bootrom only when first-time setup or recovery requires it.",
             "Install Main Firmware/fullimage, then restart in normal mode.",
             "Follow the official PM5 guide for its separate FPGA image and configuration.",
             "Verify the installed stack with the matching Client. Optional BWM setup is a separate procedure."]
        case .pm3, .pm3Easy:
            ["Prepare the matching Client and hardware-specific firmware from the same source revision.",
             "For first installation, the RRG procedure installs Bootrom then Main Firmware/fullimage.",
             "The fullimage includes its matching FPGA bitstream. No independent FPGA installation step is needed.",
             "Use the matching Client to verify the reader. Ordinary updates normally leave Bootrom unchanged."]
        case .icopy:
            ["Use the official open-source iCopy-X device-led package workflow for the exact variant.",
             "OS, internal PM firmware, HMI and matching client/resources have independent package ownership.",
             "ProxCmd_ does not install iCopy-X packages or expose an inferred Bootrom/FPGA sequence."]
        }
    }

    static func instructions(for target: FirmwareManagerTarget) -> FirmwareInstructions {
        let pm5 = target == .pm5
        return FirmwareInstructions(id: "first-setup-" + target.rawValue, family: target.title,
            component: "First-Time / Recovery Setup", action: "Instructions only",
            purpose: "Use this for initial commissioning or a confirmed recovery need. Normal updates use Client and Main Firmware; Bootrom and FPGA are not routine update checks.",
            before: ["These instructions do not run an installation. Bootrom and FPGA execution remain unavailable in ProxCmd_.",
                     "Bootrom changes are higher risk. A damaged bootloader can require lower-level recovery.",
                     "Do not infer a Bootrom update requirement from a newer Main Firmware version.",
                     pm5 ? "The official first-full-flash PM5 procedure calls for disconnecting the BWM; follow its battery-specific branch if applicable." : "Use only images and instructions for the positively identified hardware."],
            connection: target == .icopy ? "Follow the iCopy-X device-led guide; PC Mode does not authorize a generic Proxmark flash." :
                pm5 ? "Use the PM5 USB-C port beside the yellow button, not the side port. Connect only the intended reader." : "Use direct USB with only the intended Proxmark3 connected.",
            physical: target == .icopy ? [] : pm5 ?
                ["For Boot Mode, hold the yellow button while connecting USB for about four seconds. Release when LEDs B and D remain lit.",
                 "Lights that turn off indicate DFU, not Boot Mode. Recovery is a separate official procedure."] :
                ["Hold the device button while connecting USB. Two LEDs should remain lit.",
                 "Very old bootloaders may require the button to remain held. Follow the exact official hardware guide."],
            steps: sequence(for: target), reconnect: "Keep power and the data connection stable; follow the official reconnect and safe-disconnect instructions.",
            verification: "A reported Bootrom identity does not prove the newest Bootrom is needed. PM5 status/version output does not establish an installed Gowin bitstream version. ProxCmd_ does not claim first-time setup complete from missing evidence.",
            troubleshooting: ["PM5 recovery uses the official DFU procedure; traditional PM3 bootloader damage may require JTAG. Do not substitute one family's recovery procedure for another.",
                              "If the image, source or hardware is uncertain, stop and consult the official guide."],
            sources: [source(for: target)])
    }
}
