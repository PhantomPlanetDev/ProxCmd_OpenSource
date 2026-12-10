import Foundation

struct SerialAccessoryCandidate: Equatable {
    let endpoint: String
    let identifiedFamily: PhysicalDeviceFamily?
}

struct ICSDecoderUSBIdentity: Equatable {
    let vendorID: Int
    let productID: Int
    let deviceClass: Int
    let subclass: Int
    let deviceProtocol: Int

    var matchesObservedCH341Family: Bool {
        vendorID == 0x1A86 && productID == 0x5523 && deviceClass == 0xFF &&
            subclass == 0x00 && deviceProtocol == 0x02
    }
}

enum ICSDecoderEndpoint: Equatable {
    case serial(String)
    case usb(ICSDecoderUSBIdentity)
}

struct ICSDecoderUSBCandidate: Equatable {
    let endpoint: ICSDecoderEndpoint
    let identifiedFamily: PhysicalDeviceFamily?
}

enum ICSDecoderDiscoveryService {
    static func candidates(in deviceNames: [String]) -> [SerialAccessoryCandidate] {
        deviceNames.filter { $0.hasPrefix("cu.usb") || $0.hasPrefix("tty.usb") }
            .sorted().map { SerialAccessoryCandidate(endpoint: "/dev/" + $0, identifiedFamily: nil) }
    }

    static func usbCandidate(_ identity: ICSDecoderUSBIdentity) -> ICSDecoderUSBCandidate? {
        guard identity.matchesObservedCH341Family else { return nil }
        return ICSDecoderUSBCandidate(endpoint: .usb(identity), identifiedFamily: nil)
    }
}

struct ICSDecoderObservation: Equatable {
    let technology: String?
    let csn: String?
    let rawPACS: String?
    let bitLength: Int?
    let credentialFormat: String?
    let facilityCode: String?
    let cardNumber: String?
    let rawCredentialHex: String?
    let rawTrace: Data

    var isDecoded: Bool {
        credentialFormat != nil && facilityCode != nil && cardNumber != nil
    }
}

enum ICSDecoderAccessoryError: LocalizedError {
    case unverifiedProtocol
    case unidentifiedAccessory
    case malformedResponse
    case disconnected

    var errorDescription: String? {
        switch self {
        case .unverifiedProtocol: "The decoder protocol has not been validated."
        case .unidentifiedAccessory: "This USB accessory was not identified as an ICS Decoder."
        case .malformedResponse: "The decoder response could not be interpreted."
        case .disconnected: "The decoder disconnected during the read."
        }
    }
}

@MainActor
protocol ICSDecoderTransport: AnyObject {
    func open(endpoint: ICSDecoderEndpoint) async throws
    func exchange(_ request: Data, timeout: Duration) async throws -> Data
    func close()
}

struct ICSDecoderProtocolProfile {
    let identifier: String
    let isValidated: Bool
    let handshakeRequest: Data
    let credentialRequest: Data
    let identifies: (Data) -> Bool
    let decode: (Data) throws -> ICSDecoderObservation
}

@MainActor
final class ICSDecoderSession {
    private let transport: any ICSDecoderTransport
    private let profile: ICSDecoderProtocolProfile?
    private(set) var rawTrace = Data()

    init(transport: any ICSDecoderTransport, profile: ICSDecoderProtocolProfile?) {
        self.transport = transport
        self.profile = profile
    }

    func readCredential(at endpoint: ICSDecoderEndpoint,
                        timeout: Duration = .seconds(5)) async throws -> ICSDecoderObservation {
        guard let profile, profile.isValidated else { throw ICSDecoderAccessoryError.unverifiedProtocol }
        rawTrace = Data()
        try Task.checkCancellation()
        try await transport.open(endpoint: endpoint)
        defer { transport.close() }
        let identity = try await transport.exchange(profile.handshakeRequest, timeout: timeout)
        rawTrace.append(identity)
        guard profile.identifies(identity) else { throw ICSDecoderAccessoryError.unidentifiedAccessory }
        try Task.checkCancellation()
        let response = try await transport.exchange(profile.credentialRequest, timeout: timeout)
        rawTrace.append(response)
        try Task.checkCancellation()
        let observation = try profile.decode(response)
        return ICSDecoderObservation(technology: observation.technology, csn: observation.csn,
                                     rawPACS: observation.rawPACS, bitLength: observation.bitLength,
                                     credentialFormat: observation.credentialFormat,
                                     facilityCode: observation.facilityCode,
                                     cardNumber: observation.cardNumber,
                                     rawCredentialHex: observation.rawCredentialHex, rawTrace: rawTrace)
    }

    func cancel() { transport.close() }
}
