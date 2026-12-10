import Foundation
import Testing
@testable import ProxCommand

@MainActor
struct SecurityToolsTests {
    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle(for: ToolsFixtures.self).url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func onlyPositiveIClassAndMatchingReadOfferGuidedTools() throws {
        #expect(SecurityToolsContext(scan: nil, information: nil, readMessage: nil) == .noCard)
        let scan = try #require(ScanResultParser.parse(fixture("iclass-hf-search-live"), command: .hfSearch))
        let info = IClassInfoParser.parse(try fixture("iclass-info-live"))
        #expect(SecurityToolsContext(scan: scan, information: nil, readMessage: nil) == .needsRead)
        #expect(SecurityToolsContext(scan: scan, information: info, readMessage: nil) == .ready)
        #expect(SecurityToolsContext(scan: scan, information: info, readMessage: "Card changed") == .needsRead)
        var changed = info
        changed.csn = "00 00 00 00 00 00 00 01"
        #expect(SecurityToolsContext(scan: scan, information: changed, readMessage: nil) == .needsRead)
        for technology in ["ISO 14443-A", "MIFARE Classic", "MIFARE Ultralight", "MIFARE Plus", "MIFARE DESFire"] {
            let partial = ScanResult(frequency: .hf, detection: .detected, technology: technology,
                primaryIdentifier: "01 02 03 04", identifierLabel: "UID", rawOutput: "fixture", command: .hfSearch)
            #expect(SecurityToolsContext(scan: partial, information: nil, readMessage: nil) == .unsupported)
        }
    }

    @Test func onlyCompatibleEnabledDictionariesAndTypedModesAreOffered() throws {
        let standard = dictionary()
        var elite = dictionary()
        elite.iclassMode = .elite
        var disabled = dictionary()
        disabled.enabled = false
        let incompatible = dictionary(family: .mifareClassic)
        let device = dictionary(origin: .deviceLocal)
        let oversized = dictionary(count: 100_001)
        let list = SecurityToolsContext.dictionaries([standard, elite, disabled, incompatible, device, oversized])
        #expect(Set(list.map(\.id)) == [standard.id, elite.id])
        let ordinary = try SecurityCommand(dictionary: standard, fileURL: URL(fileURLWithPath: "/tmp/elite.dic"))
        let explicit = try SecurityCommand(dictionary: elite, fileURL: URL(fileURLWithPath: "/tmp/keys.dic"))
        #expect(ordinary.iclassMode == .standard && !ordinary.clientCommand.contains("--elite"))
        #expect(explicit.iclassMode == .elite && explicit.clientCommand.hasSuffix(" --elite"))
    }

    @Test func savedKeySelectionRejectsEliteOtherFamiliesAndOtherCards() {
        let csn = "70 CF 52 1A FE FF 12 E0"
        let standard = key(csn: csn)
        let unassociated = key(csn: nil)
        let elite = key(csn: csn, mode: .elite)
        let other = key(csn: "00 00 00 00 00 00 00 01")
        let classic = key(csn: csn, family: .mifareClassic)
        #expect(SecurityToolsContext.savedKeys([standard], csn: nil).isEmpty)
        #expect(SecurityToolsContext.savedKeys([standard, unassociated, elite, other, classic], csn: csn) == [standard, unassociated])
    }

    @Test func scanShortcutUsesTheOneSecurityToolsScreenWithoutInlineExecution() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let scan = try String(contentsOf: root.appending(path: "ProxCommand/UI/IClassCardInfoView.swift"), encoding: .utf8)
        #expect(scan.contains("Button(\"Check Keys\", action: openSecurityTools)"))
        #expect(!scan.contains("SecurityCheckView"))
        let view = try String(contentsOf: root.appending(path: "ProxCommand/UI/SecurityToolsView.swift"), encoding: .utf8)
        #expect(view.contains("case .noCard:"))
        #expect(view.contains("Button(\"Scan\")"))
        #expect(view.contains("case .unsupported:"))
        #expect(view.contains("Button(\"Terminal\")"))
        #expect(view.contains("SecurityCheckView"))
        #expect(view.contains("ProtectedAccessPanel"))
        #expect(!view.contains("RecoveryPanel"))
    }

    private func dictionary(family: KeyFamily = .iclass, origin: KeyDictionaryOrigin = .user,
                            count: Int = 1) -> KeyDictionary {
        KeyDictionary(id: UUID(), name: "Elite filename", family: family, origin: origin,
            version: nil, upstreamRevision: nil, sha256: "fixture", keyCount: count,
            fileName: "elite.dic", cardID: nil, deviceIdentifier: nil, createdAt: .now)
    }

    private func key(csn: String?, family: KeyFamily = .iclass,
                     mode: IClassKeyCheckMode = .standard) -> KeyVaultEntry {
        KeyVaultEntry(id: UUID(), name: "Test", technology: family, physicalIdentifier: csn,
            cardID: nil, application: nil, sector: nil, block: nil, role: .other, origin: .manual,
            recoveryMethod: nil, verified: false, keyByteCount: family.keyBytes, createdAt: .now,
            recoveredAt: nil, lastSuccessfulUse: nil, iclassMode: mode)
    }
}

private final class ToolsFixtures: NSObject {}
