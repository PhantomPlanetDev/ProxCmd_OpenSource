import Foundation

enum LiveCardComparisonError: LocalizedError {
    case disconnected
    case noCard
    case unknownCard
    case changedCard

    var errorDescription: String? {
        switch self {
        case .disconnected: "Connect a supported reader before comparing."
        case .noCard: "No card was detected."
        case .unknownCard: "The live card could not be identified."
        case .changedCard: "The card changed during the read. Try again."
        }
    }
}

@MainActor
enum LiveCardComparisonService {
    static func observe(frequency: ScanFrequency, connection: ConnectionModel) async throws -> SavedCard {
        guard connection.canCompareLive else {
            throw LiveCardComparisonError.disconnected
        }
        let command: DeviceCommand = frequency == .hf ? .hfSearch : .lfSearch
        try await connection.executeForComparison(command)
        try Task.checkCancellation()
        guard let scan = connection.scanResult else { throw LiveCardComparisonError.unknownCard }
        guard scan.detection != .notDetected else { throw LiveCardComparisonError.noCard }
        guard scan.detection == .detected, let technology = scan.technology else {
            throw LiveCardComparisonError.unknownCard
        }

        var iclass: IClassCardInfo?
        var basic: BasicCardInfo?
        var hid: HIDProxCardInfo?
        if connection.canReadCard {
            try await connection.readCardForComparison()
            hid = connection.hidRead.result
            iclass = connection.cardRead.result
            basic = connection.basicRead.result
        }
        try Task.checkCancellation()
        guard connection.status == .connected, connection.scanResult?.rawOutput == scan.rawOutput else {
            throw LiveCardComparisonError.changedCard
        }
        let identifier = hid?.physicalTrace ?? scan.primaryIdentifier
        guard let identifier else { throw LiveCardComparisonError.unknownCard }
        if technology == "iCLASS / PicoPass", iclass?.csn != nil, iclass?.csn != identifier {
            throw LiveCardComparisonError.changedCard
        }
        if let basic, basic.identifier != identifier { throw LiveCardComparisonError.changedCard }
        let now = Date()
        let identity = PhysicalCardIdentity(technology: hid == nil ? technology : "T5577",
                                            frequency: frequency, identifier: identifier)
        let rawRead = iclass?.rawOutput ?? basic?.rawOutput ?? hid?.rawOutput ??
            (technology == "iCLASS / PicoPass" ? connection.cardRead.output : connection.basicRead.output)
        var observation = SavedCard(id: UUID(), name: "Live card", identity: identity,
                                    readInformation: iclass, basicReadInformation: basic,
                                    hidReadInformation: hid, scanRawOutput: scan.rawOutput,
                                    readRawOutput: rawRead,
                                    createdAt: now, lastSeenAt: now)
        let event = iclass != nil || basic != nil || hid != nil ?
            DeviceProvenance.readEvent(for: connection.deviceProfile, at: now) :
            DeviceProvenance.scanEvent(for: connection.deviceProfile, at: now)
        observation.provenance = event.map { [$0] }
        return observation
    }
}
