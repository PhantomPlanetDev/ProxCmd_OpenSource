import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct FirmwareGuidanceTests {
    @Test func developmentVerificationRequiresReportedRevisionAndBuild() throws {
        let revision = "123456789" + String(repeating: "a", count: 31)
        let candidate = try PM5DevelopmentCandidate(source: FirmwareSourceIdentity(
            repository: FirmwareSourceIdentity.supported.repository, tag: "v4.23346",
            revision: revision, platform: "PM5"), description: "v4.23346-12-g123456789")
        #expect(candidate.matchesReportedBuild("v4.23346-12-g1234567"))
        #expect(!candidate.matchesReportedBuild("v4.23346-12-gabcdef0"))
        #expect(!candidate.matchesReportedBuild("v4.23346-13-g1234567"))
        #expect(!candidate.matchesReportedBuild("v4.23346"))
        #expect(!candidate.matchesReportedBuild("v4.23346-12-g1234567-dirty"))
        #expect(!candidate.matchesReportedBuild("unknown"))
    }

    @Test func instructionsArePinnedOfflineAndComponentSpecific() {
        let items = [FirmwareInstructionCatalog.main, FirmwareInstructionCatalog.bwm, FirmwareInstructionCatalog.bootrom, FirmwareInstructionCatalog.fpga, FirmwareInstructionCatalog.pm3, FirmwareInstructionCatalog.pm3Easy, FirmwareInstructionCatalog.icopy]
        #expect(Set(items.map(\.id)).count == 7)
        for item in items {
            #expect(!item.purpose.isEmpty && !item.before.isEmpty && !item.verification.isEmpty)
            #expect(!item.sources.isEmpty)
            for source in item.sources {
                #expect(source.revision.count == 40 && source.revision.allSatisfy(\.isHexDigit))
                #expect(source.url.scheme == "https" && source.url.host == "github.com")
                #expect(!source.path.isEmpty && source.reviewed == "2026-10-01")
            }
        }
        #expect(FirmwareInstructionCatalog.main.connection.contains("yellow button"))
        #expect(FirmwareInstructionCatalog.bwm.physical.joined().contains("No header"))
        #expect(FirmwareInstructionCatalog.bwm.troubleshooting.joined().contains("not automate"))
        #expect(FirmwareInstructionCatalog.pm3.action == "Update unavailable")
        #expect(FirmwareInstructionCatalog.icopy.action == "Update unavailable")
        #expect(FirmwareInstructionCatalog.pm3.physical.isEmpty)
        #expect(FirmwareInstructionCatalog.icopy.physical.isEmpty)
        #expect(FirmwareInstructionCatalog.bootrom.action == "Update unavailable")
        #expect(FirmwareInstructionCatalog.fpga.action == "Update unavailable")
    }

    @Test func instructionsAndSecretControlsHaveExplicitAccessibleActions() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func text(_ file: String) throws -> String {
            try String(contentsOf: root.appending(path: "ProxCommand/UI/" + file + ".swift"), encoding: .utf8)
        }
        let instructions = try text("FirmwareInstructionsView")
        #expect(instructions.contains("accessibilityLabel") && instructions.contains("Instructions"))
        let guide = try text("FirmwareGuideView")
        #expect(!guide.contains("Technical Details") && guide.contains("confirmationDialog"))
        #expect(guide.contains("confirmed: true") && guide.contains("cancelAction"))
        let scan = try text("SecurityCheckView")
        #expect(scan.contains("KeySecretControls") && !scan.contains("Text(key)"))
        #expect(try text("SavedKeyDetailsView").contains("KeySecretControls"))
        #expect(try !text("RecoveryPanel").contains("RECOVERY ENGINE"))
        #expect(try text("RecoveryPanel").contains("does not derive or crack"))
        #expect(try !text("TerminalSidebar").contains("Advanced Tools"))
    }
}
