import Foundation

enum CardComparisonService {
    static func compare(_ left: SavedCard, _ right: SavedCard,
                        leftDump: LibraryArtifact? = nil, rightDump: LibraryArtifact? = nil,
                        leftDetails: LibraryRecordDetails? = nil,
                        rightDetails: LibraryRecordDetails? = nil,
                        leftCapture: DeepCapture? = nil,
                        rightCapture: DeepCapture? = nil) -> CardComparison {
        var fields = [CardComparisonField]()
        var coverageSummary: String?
        func add(_ group: String, _ name: String, _ first: String?, _ second: String?) {
            let a = first?.trimmingCharacters(in: .whitespacesAndNewlines)
            let b = second?.trimmingCharacters(in: .whitespacesAndNewlines)
            let lhs = a?.isEmpty == false ? a : nil
            let rhs = b?.isEmpty == false ? b : nil
            let assessment: ComparisonAssessment = lhs == nil || rhs == nil ? .unavailable :
                lhs == rhs ? .same : .different
            fields.append(CardComparisonField(id: group + "." + name, group: group, name: name,
                                              left: lhs, right: rhs, assessment: assessment))
        }
        add("Identity", "Tag Type", left.formFactor, right.formFactor)
        add("Identity", "Technology", left.identity.technology, right.identity.technology)
        add("Identity", "Frequency", left.identity.frequency.rawValue, right.identity.frequency.rawValue)
        add("Identity", "Chipset", left.hidReadInformation?.chipType ?? left.readInformation?.chip,
            right.hidReadInformation?.chipType ?? right.readInformation?.chip)
        add("Identity", "Physical Identifier", left.identity.identifier, right.identity.identifier)

        let lc = (left.readInformation?.decodedCredentials.count == 1 ? left.readInformation?.decodedCredentials.first : nil).map {
            ScanCredentialCandidate(format: $0.format, facilityCode: $0.facilityCode,
                                    cardNumber: $0.cardNumber, parity: $0.parity)
        }
        let rc = (right.readInformation?.decodedCredentials.count == 1 ? right.readInformation?.decodedCredentials.first : nil).map {
            ScanCredentialCandidate(format: $0.format, facilityCode: $0.facilityCode,
                                    cardNumber: $0.cardNumber, parity: $0.parity)
        }
        add("Credential", "Format", lc?.format, rc?.format)
        add("Credential", "Facility Code", lc?.facilityCode, rc?.facilityCode)
        add("Credential", "Card Number", lc?.cardNumber, rc?.cardNumber)
        add("Credential", "Raw Credential", left.hidReadInformation?.observedCredential,
            right.hidReadInformation?.observedCredential)
        add("Credential", "Candidates", candidates(left), candidates(right))

        add("Data", "Page 0", words(left.hidReadInformation?.page0), words(right.hidReadInformation?.page0))
        add("Data", "Page 1", words(left.hidReadInformation?.page1), words(right.hidReadInformation?.page1))
        add("Data", "Selected Dump Bytes", leftDump?.sha256, rightDump?.sha256)
        if let leftCapture, let rightCapture,
           leftCapture.technology == rightCapture.technology,
           leftCapture.captureType == rightCapture.captureType,
           Set(leftCapture.regions.map(\.address)).count == leftCapture.regions.count,
           Set(rightCapture.regions.map(\.address)).count == rightCapture.regions.count {
            let first = Dictionary(uniqueKeysWithValues: leftCapture.regions.map { ($0.address, $0.bytes) })
            let second = Dictionary(uniqueKeysWithValues: rightCapture.regions.map { ($0.address, $0.bytes) })
            let addresses = Set(first.keys).union(second.keys).sorted()
            for address in addresses {
                let a = first[address].map(hex)
                let b = second[address].map(hex)
                let assessment: ComparisonAssessment = a == nil ? .onlySecond :
                    b == nil ? .onlyFirst : a == b ? .same : .different
                fields.append(CardComparisonField(id: "Data.Block.\(address)", group: "Data",
                                                  name: "Block \(address)", left: a, right: b,
                                                  assessment: assessment))
            }
            let shared = Set(first.keys).intersection(second.keys).count
            let coverage = leftCapture.coverage == .complete && rightCapture.coverage == .complete ?
                "complete captures" : "partial card coverage"
            coverageSummary = "\(shared) corresponding blocks compared · \(addresses.count) shown · " + coverage
        } else if let leftCapture, rightCapture == nil {
            for region in leftCapture.regions {
                fields.append(CardComparisonField(id: "Data.FirstBlock.\(region.address)", group: "Data",
                                                  name: "Block \(region.address)", left: hex(region.bytes),
                                                  right: nil, assessment: .onlyFirst))
            }
            coverageSummary = "Deep data captured only in First · partial card coverage"
        } else if let rightCapture, leftCapture == nil {
            for region in rightCapture.regions {
                fields.append(CardComparisonField(id: "Data.SecondBlock.\(region.address)", group: "Data",
                                                  name: "Block \(region.address)", left: nil,
                                                  right: hex(region.bytes), assessment: .onlySecond))
            }
            coverageSummary = "Deep data captured only in Second · partial card coverage"
        } else if leftCapture != nil || rightCapture != nil {
            coverageSummary = "Deep data unavailable for a corresponding comparison"
        }

        add("Technical", "Card Type", left.readInformation?.cardType, right.readInformation?.cardType)
        add("Technical", "Memory", left.readInformation?.memory, right.readInformation?.memory)
        add("Technical", "Application", left.readInformation?.applicationMode, right.readInformation?.applicationMode)
        add("Technical", "Security", left.readInformation?.securityState, right.readInformation?.securityState)
        add("Technical", "PM5 Classification", left.readInformation?.credential, right.readInformation?.credential)
        add("Technical", "Configuration", left.hidReadInformation?.configuration ?? left.readInformation?.configuration,
            right.hidReadInformation?.configuration ?? right.readInformation?.configuration)
        add("Technical", "E-purse", left.readInformation?.epurse, right.readInformation?.epurse)
        add("Technical", "Issuer Area", left.readInformation?.applicationIssuerArea, right.readInformation?.applicationIssuerArea)
        add("Technical", "Kd / Debit Key", left.readInformation?.debitKeyState, right.readInformation?.debitKeyState)
        add("Technical", "Kc / Credit Key", left.readInformation?.creditKeyState, right.readInformation?.creditKeyState)
        add("Technical", "ATQA", left.basicReadInformation?.atqa, right.basicReadInformation?.atqa)
        add("Technical", "SAK", left.basicReadInformation?.sak, right.basicReadInformation?.sak)
        add("Technical", "Clock", left.basicReadInformation?.clock, right.basicReadInformation?.clock)
        add("Technical", "Modulation", left.hidReadInformation?.modulation, right.hidReadInformation?.modulation)
        add("Technical", "Bit Rate", left.hidReadInformation?.bitRate, right.hidReadInformation?.bitRate)
        add("Technical", "Selected Dump", leftDump.map { "\($0.name) · \($0.byteCount) bytes" },
            rightDump.map { "\($0.name) · \($0.byteCount) bytes" })
        return CardComparison(fields: fields.filter { $0.left != nil || $0.right != nil },
                              coverageSummary: coverageSummary)
    }

    nonisolated private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private static func words(_ values: [UInt32]?) -> String? {
        guard let values, !values.isEmpty else { return nil }
        return values.map { String(format: "%08X", $0) }.joined(separator: " ")
    }

    private static func candidates(_ card: SavedCard) -> String? {
        let values: [String]
        if let hid = card.hidReadInformation {
            values = hid.credentialCandidates.map { "\($0.format) · \($0.facilityCode ?? "?") / \($0.cardNumber ?? "?")" }
        } else {
            values = card.readInformation?.decodedCredentials.map {
                "\($0.format) · \($0.facilityCode) / \($0.cardNumber) · Parity: \($0.parity)"
            } ?? []
        }
        return values.isEmpty ? nil : values.sorted().joined(separator: "; ")
    }
}
