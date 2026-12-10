import Foundation

struct FirmwareInstructionSource: Identifiable {
    let repository: String
    let path: String
    let revision: String
    let title: String
    var reviewed = "2026-10-01"
    var id: String { repository + path }
    var url: URL { URL(string: "https://github.com/" + repository + "/blob/" + revision + "/" + path)! }
}

struct FirmwareInstructions: Identifiable {
    let id: String
    let family: String
    let component: String
    let action: String
    let purpose: String
    let before: [String]
    let connection: String
    let physical: [String]
    let steps: [String]
    let reconnect: String
    let verification: String
    let troubleshooting: [String]
    let sources: [FirmwareInstructionSource]
    var title: String { family + " · " + component }
}

enum FirmwareInstructionCatalog {
    static let rrgRevision = "e6d7cd1f9d330b930073f32cda06e308774cd36d"
    static let bwmRevision = "4818511a2b179c61f80f54b5f825428cba51deb8"
    static let pm5Source = FirmwareInstructionSource(repository: "RfidResearchGroup/proxmark3",
        path: "doc/md/PM5_Start_Here/Getting_Started_With_PM5.md", revision: rrgRevision,
        title: "Getting Started with the Proxmark5")
    static let bwmSource = FirmwareInstructionSource(repository: "RfidResearchGroup/Proxmark5_BWM_esp32",
        path: "BWM-ESP-BUILDING.md", revision: bwmRevision, title: "BWM Build and Update Guide")
    static let troubleshootingSource = FirmwareInstructionSource(repository: "RfidResearchGroup/proxmark3",
        path: "doc/md/Installation_Instructions/Troubleshooting.md", revision: rrgRevision,
        title: "Proxmark Troubleshooting")
    static let main = FirmwareInstructions(id: "pm5-main", family: "Proxmark5", component: "Main Firmware",
        action: "Flash Main Firmware", purpose: "The software that runs the PM5 and provides its RFID features.",
        before: ["Prepare the selected firmware and matching client first.",
                 "Connect only the intended Proxmark reader. Disconnect other Proxmark readers.",
                 "Local compilation requires Xcode Command Line Tools. Homebrew and full Xcode are not required."],
        connection: "Use a USB data cable in the PM5 USB-C port beside the yellow button, not the side USB port.",
        physical: ["Disconnect the PM5. Hold the yellow button while reconnecting the USB data cable.",
                   "Hold for about four seconds, then release when LEDs B and D remain lit.",
                   "If those lights turn off, disconnect and try again. That is DFU mode, not the required bootloader mode."],
        steps: ["ProxCmd_ checks the reader, matching client and firmware before showing bootloader instructions.",
                "Choose Check Bootloader. ProxCmd_ verifies the same USB device and its bootloader response.",
                "Review the final confirmation, then choose Flash Main Firmware. Checks run again before flashing.",
                "Only Main Firmware is installed. Bootrom, FPGA and the wireless module are unchanged."],
        reconnect: "Keep the PM5 connected while ProxCmd_ waits for it to return. If automatic reconnect fails, follow the on-screen reconnect instructions.",
        verification: "Success requires the same PM5 to reconnect and report the expected firmware and matching client. Transfer completion alone is not verified success.",
        troubleshooting: ["Before flashing: check the cable, USB port and bootloader lights, then retry the check. No firmware has been written.",
                          "If flashing is interrupted, keep the PM5 connected and follow the reported failure reason. Do not start a different component update.",
                          "If transfer finished but verification did not, reconnect the same PM5 in normal mode and choose Retry Verification.",
                          "First-time full provisioning, DFU and Bootrom recovery described upstream are separate procedures and are not automated here."],
        sources: [pm5Source, troubleshootingSource])
    static let bwm = FirmwareInstructions(id: "pm5-bwm", family: "Proxmark5", component: "Wireless Module / BWM",
        action: "Update Wireless Module", purpose: "Firmware for the optional battery, Bluetooth and Wi-Fi module.",
        before: ["The PM5 needs BWM-capable Main Firmware and a responding wireless module.",
                 "ProxCmd_ requires a verified battery charge of at least 50%.",
                 "Download the official ESP32-C2 application image. ProxCmd_ checks its type and integrity."],
        connection: "The update uses the existing PM5-to-module link. USB is recommended so a wireless restart does not interrupt the Mac connection.",
        physical: ["Keep the PM5 powered and connected throughout the update. No header connection is needed for normal OTA."],
        steps: ["ProxCmd_ checks PM5 identity, module response, battery and the downloaded image.",
                "Confirm Update Wireless Module. These checks run again before upload.",
                "The wireless module and PM5 restart after upload. Bluetooth and Wi-Fi may disappear temporarily."],
        reconnect: "Reconnect the same PM5, then choose Retry Verification.",
        verification: "ProxCmd_ checks the PM5 identity and running BWM version. An upload acknowledgement is not verified success.",
        troubleshooting: ["If the module does not respond, normal OTA is unavailable. Check that it is fitted, powered and supported by Main Firmware.",
                          "A fully unresponsive module may require separate physical-header recovery. ProxCmd_ does not automate that procedure.",
                          "If the running version cannot be determined, installation is not confirmed. Refresh the same PM5 and follow the official guide."],
        sources: [bwmSource, FirmwareInstructionSource(repository: "RfidResearchGroup/proxmark3",
            path: "doc/md/PM5_Start_Here/PM5-BWM-USAGE.md", revision: rrgRevision, title: "PM5 Battery and Wireless Guide")])
    static let bootrom = unsupported(id: "pm5-bootrom", family: "Proxmark5", component: "Bootrom",
        purpose: "Startup firmware used to boot and recover the PM5.",
        limitation: "Bootrom updating is not supported in ProxCmd_. Main Firmware does not replace it.", source: pm5Source)
    static let fpga = unsupported(id: "pm5-fpga", family: "Proxmark5", component: "FPGA",
        purpose: "Programmable logic used for RF signal processing.",
        limitation: "FPGA updating is not supported in ProxCmd_. Main Firmware does not replace it.", source: pm5Source)
    static let pm3 = unsupported(id: "pm3", family: "Proxmark3", component: "Firmware",
        purpose: "The firmware that runs the Proxmark3 reader.",
        limitation: "ProxCmd_ does not install PM3 firmware yet. PM3 needs its own verified image, hardware and bootloader procedure. PM5 packages cannot be used.", source: troubleshootingSource)
    static let pm3Easy = unsupported(id: "pm3-easy", family: "Proxmark3 Easy 512 KB", component: "Firmware",
        purpose: "Firmware for the supported 512 KB PM3 Easy hardware.",
        limitation: "ProxCmd_ does not install PM3 Easy firmware yet. Smaller-memory and ambiguous variants remain unsupported. PM5 packages cannot be used.", source: troubleshootingSource)
    static let icopy = unsupported(id: "icopy-flash", family: "iCopy-X Flash", component: "Software Update",
        purpose: "iCopy-X updates have separate OS, internal Proxmark and HMI versions.",
        limitation: "ProxCmd_ does not install iCopy-X updates yet. The official Flash IPK is installed using the device's own update workflow. PC Mode and an internal Iceman version do not authorize a PM5 or PM3 flash.",
        source: FirmwareInstructionSource(repository: "lab-401/icopy-x", path: "README.md",
            revision: "28e817ff1fad1607122ab662b302f2dd9beaf142", title: "iCopy-X Open · Installation"))

    private static func unsupported(id: String, family: String, component: String, purpose: String,
                                    limitation: String, source: FirmwareInstructionSource) -> FirmwareInstructions {
        FirmwareInstructions(id: id, family: family, component: component, action: "Update unavailable",
            purpose: purpose, before: [limitation], connection: "No update connection is enabled in ProxCmd_.",
            physical: [], steps: [], reconnect: "Use the official device-specific guidance.",
            verification: "No installation or verification is performed by ProxCmd_ for this component.",
            troubleshooting: ["Use the official instructions for your exact hardware. Do not substitute another device's firmware."],
            sources: [source])
    }
}
