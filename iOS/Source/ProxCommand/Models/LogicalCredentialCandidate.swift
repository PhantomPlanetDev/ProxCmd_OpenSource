import Foundation

struct LogicalCredentialCandidate: Equatable, Identifiable {
    let id: Int
    let formatName: String
    let bitLength: Int?
    let facilityCode: String
    let cardNumber: String
    let parity: String
    let source: String
}

extension IClassCardInfo {
    var logicalCredentialCandidates: [LogicalCredentialCandidate] {
        decodedCredentials.enumerated().map { index, report in
            LogicalCredentialCandidate(
                id: index,
                formatName: report.format == "H10301" ? "HID H10301" : report.format,
                bitLength: report.format == "H10301" || report.format == "Indala 26-bit" ? 26 : nil,
                facilityCode: report.facilityCode,
                cardNumber: report.cardNumber,
                parity: report.parity == "ok" ? "Valid" : report.parity,
                source: "Reported by PM5"
            )
        }
    }
}
