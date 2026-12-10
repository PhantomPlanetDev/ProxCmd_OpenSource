struct IClassCardInfo: Codable, Equatable {
    var technology: String?
    var csn: String?
    var configuration: String?
    var epurse: String?
    var applicationIssuerArea: String?
    var applicationMode: String?
    var securityState: String?
    var memory: String?
    var credential: String?
    var cardType: String?
    var chip: String?
    var debitKeyState: String?
    var creditKeyState: String?
    var reportedAA1Key: String?
    var reportedAA2Key: String?
    var decodedCredentials: [IClassCredentialReport] = []
    let rawOutput: String
    var command: DeviceCommand { .iclassInfo }
}

struct IClassCredentialReport: Codable, Equatable {
    let format: String
    let facilityCode: String
    let cardNumber: String
    let parity: String
}
