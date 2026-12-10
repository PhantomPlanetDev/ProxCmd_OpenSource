import Foundation

enum PM5ClientFreshness: String {
    case latest = "Latest"
    case older = "Older"
    case newerDevelopment = "Newer / Development"
    case unknown = "Unknown"
}

enum PM5SourcePairing: String {
    case matched = "Matched"
    case firmwareOlder = "Firmware older"
    case firmwareNewer = "Firmware newer"
    case differentRevision = "Different revision"
    case unknown = "Unknown"
}

enum PM5ProtocolState: String {
    case communicating = "Communicating"
    case mismatch = "Mismatch"
    case unknown = "Unknown"
}

struct PM5Status: Equatable {
    let clientDescription: RRGGitDescription?
    let firmwareDescription: RRGGitDescription?
    let clientFreshness: PM5ClientFreshness
    let pairing: PM5SourcePairing
    let protocolState: PM5ProtocolState
    let approvedUpdateAvailable: Bool

    static func evaluate(profile: DeviceProfile?, clientSourceCommit: String? = nil,
                         latestUpstreamCommit: String? = nil,
                         latestUpstreamDescription: RRGGitDescription? = nil,
                         protocolMismatch: Bool = false,
                         approvedUpdate: ApprovedPM5Firmware? = FirmwareCatalog.local.approvedUpdate) -> Self {
        let client = RRGGitDescription.parse(profile?.firmware.clientVersion)
        let firmware = RRGGitDescription.parse(profile?.firmware.version)
        let activeCommit = validatedCommit(clientSourceCommit)
        let upstreamCommit = validatedCommit(latestUpstreamCommit)
        let freshness: PM5ClientFreshness
        if client?.dirty == false, let activeCommit, let upstreamCommit, activeCommit == upstreamCommit {
            freshness = .latest
        } else if let client, let latestUpstreamDescription, !client.dirty,
                  !latestUpstreamDescription.dirty,
                  client.release < latestUpstreamDescription.release {
            freshness = .older
        } else if let client, let latestUpstreamDescription, !client.dirty,
                  !latestUpstreamDescription.dirty,
                  client.release > latestUpstreamDescription.release {
            freshness = .newerDevelopment
        } else {
            freshness = .unknown
        }
        return Self(clientDescription: client, firmwareDescription: firmware,
                    clientFreshness: freshness,
                    pairing: pairing(client: client, firmware: firmware, clientSourceCommit: activeCommit),
                    protocolState: protocolMismatch ? .mismatch : profile?.connection.state == .connected ? .communicating : .unknown,
                    approvedUpdateAvailable: approvedUpdate != nil)
    }

    private static func pairing(client: RRGGitDescription?, firmware: RRGGitDescription?,
                                clientSourceCommit: String?) -> PM5SourcePairing {
        guard let client, let firmware else { return .unknown }
        guard !client.dirty, !firmware.dirty else { return .unknown }
        if client.release < firmware.release { return .firmwareNewer }
        if client.release > firmware.release { return .firmwareOlder }
        if let clientSourceCommit, let firmwareCommit = firmware.abbreviatedCommit,
           firmwareCommit.count == 40, clientSourceCommit == firmwareCommit {
            return .matched
        }
        if client.abbreviatedCommit != nil, firmware.abbreviatedCommit != nil,
           client.abbreviatedCommit != firmware.abbreviatedCommit {
            return .differentRevision
        }
        return .unknown
    }

    private static func validatedCommit(_ value: String?) -> String? {
        guard let value, value.count == 40, value.allSatisfy(\.isHexDigit) else { return nil }
        return value.lowercased()
    }
}
