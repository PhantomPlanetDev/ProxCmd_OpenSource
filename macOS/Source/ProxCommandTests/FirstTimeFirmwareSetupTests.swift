import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirstTimeFirmwareSetupTests {
    @Test func stableIdentityKeepsOfficialCodename() {
        let identity = FirmwareIdentityPresentation(raw: "Iceman/master/v4.23346")
        #expect(identity.displayName == "Frosty Lemon · v4.23346")
        #expect(identity.revision == nil)
        #expect(identity.raw == "Iceman/master/v4.23346")
    }

    @Test func developmentPresentationDoesNotChangeCompatibilityEvidence() {
        let raw = "Iceman/HEAD/v4.23346-93-g256f30f0f-suspect"
        let identity = FirmwareIdentityPresentation(raw: raw)
        #expect(identity.displayName == "v4.23346 (Development Build)")
        #expect(identity.revision == "g256f30f0f")
        #expect(!identity.displayName.contains("-suspect"))
        #expect(identity.raw == raw)
        #expect(identity.description?.dirty == true)
    }

    @Test func unknownIdentityDoesNotFabricateVersionOrRevision() {
        let identity = FirmwareIdentityPresentation(raw: "custom-unknown")
        #expect(identity.displayName == "custom-unknown")
        #expect(identity.revision == nil)
    }

    @Test func setupSequenceDistinguishesPM5FromTraditionalFullimage() {
        let pm5 = FirmwareSetupGuide.sequence(for: .pm5)
        #expect(pm5[0].contains("matching Client"))
        #expect(pm5[1].contains("Bootrom"))
        #expect(pm5[2].contains("Main Firmware"))
        #expect(pm5[3].contains("separate FPGA"))
        for target in [FirmwareManagerTarget.pm3, .pm3Easy] {
            let sequence = FirmwareSetupGuide.sequence(for: target)
            #expect(sequence[1].contains("Bootrom then Main Firmware"))
            #expect(sequence[2].contains("includes its matching FPGA"))
            #expect(!sequence.joined().contains("Gowin"))
        }
    }

    @Test func targetInstructionsRemainInformationalWithOfficialSources() {
        for target in FirmwareManagerTarget.allCases {
            let guide = FirmwareSetupGuide.instructions(for: target)
            #expect(guide.action == "Instructions only")
            #expect(guide.sources.first?.url == FirmwareSetupGuide.officialURL(for: target))
            #expect(guide.before.contains { $0.contains("execution remain unavailable") })
        }
        #expect(FirmwareSetupGuide.officialURL(for: .pm5).path.contains(FirmwareSetupGuide.pm5Path))
        #expect(FirmwareSetupGuide.officialURL(for: .pm3).path.contains(FirmwareSetupGuide.pm3Path))
        #expect(FirmwareSetupGuide.officialURL(for: .icopy).host == "github.com")
        #expect(FirmwareSetupGuide.sequence(for: .icopy).joined().contains("does not install"))
    }

    @Test func fpgaDescriptionsNeverInventInstalledVersion() {
        #expect(FirmwareSetupGuide.fpgaPurpose(for: .pm5).contains("Main Firmware does not include"))
        #expect(FirmwareSetupGuide.fpgaPurpose(for: .pm3Easy).contains("included in Main Firmware"))
        #expect(FirmwareSetupGuide.fpgaPurpose(for: .icopy).contains("device-specific"))
        #expect(!FirmwareSetupGuide.fpgaPurpose(for: .pm5).contains("All-In-One"))
    }
}
