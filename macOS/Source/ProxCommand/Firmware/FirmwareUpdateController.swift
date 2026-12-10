import Foundation
import Observation

@MainActor
@Observable
final class FirmwareUpdateController {
    let sourceSelection = PM5SourceSelection()
    private(set) var workflow = FirmwareUpdateWorkflow()
    private(set) var isWorking = false
    private(set) var progress = ""
    private(set) var diagnostics = ""
    private(set) var target = FirmwareInstallTarget.update
    private(set) var isPreparingClient = false
    private(set) var clientProgress = ""
    private(set) var clientError: String?
    private(set) var developmentCandidate: PM5DevelopmentCandidate?
    private(set) var developmentError: String?
    private(set) var isRefreshingDevelopment = false
    private(set) var developmentMetadata = PM5SourceBuildMetadata(capabilitiesVersion: nil, supportsBWM: false)
    private(set) var postFlashExactRevisionVerified: Bool?
    private var developmentRecord: PM5DevelopmentTestRecord?

    private let discovery: any FirmwareUSBDiscovering
    private let bootloaderProbe: any FirmwareBootloaderProbing
    private let preparation: FirmwarePreparationService
    private let componentPreparation: FirmwareComponentPreparationService?
    private let executor: FirmwareExecutor
    private let payloadVerifier: any FirmwarePayloadVerifying
    private var runtime: ActivatedFirmwareRuntime?
    private var preparedClient: PreparedFirmwareClient?
    private var originalProfile: DeviceProfile?
    private var originalUSB: FirmwareUSBDevice?
    private var bootloader: VerifiedBootloader?
    private var userConfirmed = false
    private var verificationGate: FirmwareUpdateGate?
    private let reconnectAttempts: Int
    private let reconnectPause: () async throws -> Void

    convenience init() {
        let approvedSources = FirmwareRestoreCatalog.production.approvedSources
        self.init(
            discovery: MacFirmwareUSBDiscovery(),
            bootloaderProbe: SerialBootloaderProbe(exchange: LocalBootloaderSerialExchange()),
            preparation: FirmwarePreparationService(
            acquirer: CachedRRGSourceAcquirer(root: CachedRRGSourceAcquirer.applicationSupport.root, approvedSources: approvedSources),
            preparer: LocalPM5CompatibilityPreparer(approvedSources: approvedSources),
            store: FirmwareRuntimeStore(root: FirmwareRuntimeStore.applicationSupport.root, approvedSources: approvedSources),
            clientVerifier: LocalFirmwareClientVerifier(approvedSources: approvedSources)
            ),
            executor: FirmwareExecutor(runner: LocalFirmwareProcessRunner(), clientVerifier: LocalFirmwareClientVerifier(approvedSources: approvedSources)),
            componentPreparation: FirmwareComponentPreparationService(
                acquirer: CachedRRGSourceAcquirer(root: CachedRRGSourceAcquirer.applicationSupport.root, approvedSources: approvedSources),
                builder: LocalPM5CompatibilityPreparer(approvedSources: approvedSources),
                clientStore: PreparedFirmwareClientStore(root: PreparedFirmwareClientStore.applicationSupport.root,
                                                        approvedSources: approvedSources),
                runtimeStore: FirmwareRuntimeStore(root: FirmwareRuntimeStore.applicationSupport.root, approvedSources: approvedSources),
                verifier: LocalFirmwareClientVerifier(approvedSources: approvedSources))
        )
    }

    init(
        discovery: any FirmwareUSBDiscovering,
        bootloaderProbe: any FirmwareBootloaderProbing,
        preparation: FirmwarePreparationService,
        executor: FirmwareExecutor,
        componentPreparation: FirmwareComponentPreparationService? = nil,
        payloadVerifier: (any FirmwarePayloadVerifying)? = nil,
        reconnectAttempts: Int = 45,
        reconnectPause: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }
    ) {
        self.reconnectAttempts = reconnectAttempts
        self.reconnectPause = reconnectPause
        self.discovery = discovery
        self.bootloaderProbe = bootloaderProbe
        self.preparation = preparation
        self.componentPreparation = componentPreparation
        self.executor = executor
        self.payloadVerifier = payloadVerifier ?? ApprovedFirmwarePayloadVerifier()
        self.preparedClient = try? componentPreparation?.clientStore.retained(set: FirmwareCatalog.local.latestSupported)
    }

    var canStart: Bool { [.idle, .failed, .preparationFailed, .cancelled, .complete].contains(workflow.phase) && !isWorking && !isPreparingClient }
    var installedVersion: String? { originalProfile?.firmware.version }
    var targetName: String { target.set.release.displayName }
    var clientStatus: FirmwareClientStatus {
        FirmwareClientStatus.prepared(runtime, set: target.set) ??
            FirmwareClientStatus.preparedClient(preparedClient, set: target.set) ?? .bundled(supported: target.set)
    }
    var clientVerificationDetails: String? { preparedClient?.verificationDetails(set: target.set) }
    var clientSourceChecksum: String? {
        runtime?.runtime.manifest.clientSourceChecksum ?? preparedClient?.manifest.sourceChecksum
    }

    func activeClientSourceCommit(connection: ConnectionModel) -> String? {
        if let runtime, connection.isUsingClient(runtime.runtime.clientURL) {
            return runtime.runtime.manifest.source.revision
        }
        if let preparedClient, connection.isUsingClient(preparedClient.executable) {
            return preparedClient.manifest.source.revision
        }
        if let active = PM5DevelopmentActivationStore.applicationSupport.verifiedRuntime(),
           connection.isUsingClient(active.clientURL) {
            return active.manifest.source.revision
        }
        return nil
    }

    func isUsingRuntime(_ set: FirmwareCompatibilitySet) -> Bool {
        guard target.set == set, runtime != nil else { return false }
        return isWorking || ![.idle, .cancelled, .failed, .preparationFailed, .complete].contains(workflow.phase)
    }

    func reset() {
        guard canStart else { return }
        workflow = FirmwareUpdateWorkflow()
        target = .update
        runtime = nil
        preparedClient = try? componentPreparation?.clientStore.retained(set: target.set)
        originalProfile = nil
        originalUSB = nil
        bootloader = nil
        userConfirmed = false
        verificationGate = nil
        progress = ""
        diagnostics = ""
        postFlashExactRevisionVerified = nil
    }

    func selectTarget(_ newTarget: FirmwareInstallTarget) {
        guard canStart, (try? newTarget.validate()) != nil else { return }
        if target != newTarget {
            reset()
            clientError = nil
            clientProgress = ""
        }
        target = newTarget
        runtime = nil
        preparedClient = try? componentPreparation?.clientStore.retained(set: newTarget.set)
    }

    func prepareClient(target newTarget: FirmwareInstallTarget) async {
        guard !isPreparingClient, !isWorking, let componentPreparation else { return }
        do { try newTarget.validate() } catch { return }
        target = newTarget
        runtime = nil
        preparedClient = nil
        clientError = nil
        isPreparingClient = true
        clientProgress = "Preparing matching Iceman client on this Mac"
        do {
            let workspace = FileManager.default.temporaryDirectory.appending(path: "ProxCommand-Client-" + UUID().uuidString)
            preparedClient = try await componentPreparation.prepareClient(set: newTarget.set, source: newTarget.source,
                                                                          workspace: workspace)
            clientProgress = "Matching client verified"
        } catch {
            clientError = error.localizedDescription
            clientProgress = "Client verification failed"
        }
        isPreparingClient = false
    }

    func prepare(connection: ConnectionModel) async {
        await prepare(connection: connection, target: .update)
    }

    func refreshDevelopmentCandidate() async {
        guard !isRefreshingDevelopment, canStart else { return }
        isRefreshingDevelopment = true
        developmentError = nil
        do {
            developmentCandidate = try await PM5DevelopmentDiscovery.applicationSupport.refresh()
            if let developmentCandidate {
                developmentMetadata = PM5SourceBuildMetadata.read(at: CachedRRGSourceAcquirer.applicationSupport.root
                    .appending(path: developmentCandidate.source.tag).appending(path: developmentCandidate.fullCommit))
                if let selected = sourceSelection.target(latest: developmentCandidate) { selectTarget(selected) }
            }
        } catch {
            developmentCandidate = nil
            developmentError = error.localizedDescription
        }
        isRefreshingDevelopment = false
    }

    func selectBWMHostBuild(_ enabled: Bool) {
        guard canStart, !enabled || developmentMetadata.supportsBWM, let current = developmentCandidate,
              let candidate = try? PM5DevelopmentCandidate(source: current.source,
                  description: current.description, bwmHostBuild: enabled) else { return }
        sourceSelection.setIncludeBWM(enabled)
        developmentCandidate = candidate
        selectTarget(.development(candidate))
    }

    func leaveDevelopmentMode() {
        guard canStart else { return }
        reset()
    }

    func prepareDevelopment(connection: ConnectionModel, candidate: PM5DevelopmentCandidate) async {
        guard developmentCandidate == candidate else { return }
        await prepare(connection: connection, target: .development(candidate))
    }

    func prepareRestore(connection: ConnectionModel, candidate: ApprovedPM5Firmware, catalog: FirmwareRestoreCatalog) async {
        await prepare(connection: connection, target: .restore(candidate, catalog))
    }

    func prepareSource(connection: ConnectionModel, target newTarget: FirmwareInstallTarget) async {
        guard canStart else { return }
        selectTarget(newTarget)
        if componentPreparation != nil && !clientStatus.validatedForInstall {
            await prepareClient(target: newTarget)
            guard clientStatus.validatedForInstall else { return }
        }
        await prepare(connection: connection, target: newTarget)
    }

    private func prepare(connection: ConnectionModel, target newTarget: FirmwareInstallTarget) async {
        guard canStart, !connection.firmwareOperationActive else { return }
        do { try newTarget.validate() } catch { return }
        workflow = FirmwareUpdateWorkflow()
        target = newTarget
        runtime = nil
        originalProfile = nil
        originalUSB = nil
        bootloader = nil
        userConfirmed = false
        verificationGate = nil
        isWorking = true
        progress = componentPreparation == nil ? "Preparing official RRG PM5 firmware and matching client" :
            "Preparing official RRG PM5 firmware"
        diagnostics = ""
        postFlashExactRevisionVerified = nil
        if case .development(let candidate) = newTarget {
            developmentRecord = PM5DevelopmentTestRecord(
                id: UUID(), timestamp: .now, targetDescription: candidate.description,
                exactSourceCommit: candidate.fullCommit, clientSourceCommit: candidate.fullCommit,
                fullimageSourceCommit: candidate.fullCommit,
                preparationResult: "Preparing", flashResult: "Not started",
                reportedFirmwareBuild: nil, pairing: nil, protocolState: nil)
        } else {
            developmentRecord = nil
        }
        do {
            try workflow.advance(to: .preparing)
            let workspace = FileManager.default.temporaryDirectory.appending(path: "ProxCommand-Firmware-" + UUID().uuidString)
            if let componentPreparation {
                guard let preparedClient else { throw FirmwarePreparationError.clientVerificationFailed }
                runtime = try await componentPreparation.prepareFirmware(set: newTarget.set, source: newTarget.source,
                                                                          client: preparedClient, workspace: workspace)
            } else {
                switch newTarget {
                case .update:
                    runtime = try await preparation.prepareLatestSupported(workspace: workspace, progress: { self.progress = $0 })
                case .restore(let candidate, _):
                    runtime = try await preparation.prepare(set: candidate.set, source: candidate.source, workspace: workspace, progress: { self.progress = $0 })
                case .development(let candidate):
                    runtime = try await preparation.prepare(set: candidate.set, source: candidate.source, workspace: workspace, progress: { self.progress = $0 })
                }
            }
            guard let runtime else { throw FirmwarePreparationError.missingComponent }
            try payloadVerifier.verify(runtime, set: newTarget.set)
            try workflow.advance(to: .ready)
            progress = "Verified compatibility set ready"
            if developmentRecord != nil {
                developmentRecord?.preparationResult = "Verified"
                saveDevelopmentRecord()
            }
        } catch {
            workflow.fail(.preparationFailed, diagnostic: error.localizedDescription)
            diagnostics = error.localizedDescription
            if developmentRecord != nil {
                developmentRecord?.preparationResult = "Failed: " + error.localizedDescription
                saveDevelopmentRecord()
            }
        }
        isWorking = false
    }

    func continueToBootloader(connection: ConnectionModel) {
        guard workflow.phase == .ready, let runtime, clientStatus.validatedForInstall,
              let endpoint = connection.activeEndpoint,
              let profile = connection.deviceProfile,
              profile.isFirmwareManagementEligible,
              profile.connection.transport == .usb else { return }
        do {
            try payloadVerifier.verify(runtime, set: target.set)
            try preparation.clientVerifier.verify(runtime.runtime, set: target.set)
            try runtime.verify(set: target.set)
        } catch {
            workflow.fail(.preparationFailed, diagnostic: error.localizedDescription)
            diagnostics = error.localizedDescription
            return
        }
        let matches = discovery.devices().filter { $0.contains(endpoint.address) }
        guard matches.count == 1, let reserved = connection.reserveForFirmware(),
              reserved.1 == endpoint else {
            workflow.fail(matches.count > 1 ? .ambiguousDevice : .wrongDevice, diagnostic: "The connected PM5 USB identity could not be established.")
            return
        }
        originalProfile = reserved.0
        originalUSB = matches[0]
        do {
            try workflow.advance(to: .awaitingBootloader)
            progress = "Waiting for bootloader"
        } catch {
            workflow.fail(.preparationFailed, diagnostic: error.localizedDescription)
            diagnostics = error.localizedDescription
            connection.releaseFirmwareReservation()
        }
    }

    func checkBootloader(connection: ConnectionModel) async {
        guard workflow.phase == .awaitingBootloader, let originalUSB, let runtime else { return }
        isWorking = true
        var stage = "matching client verification"
        do {
            try await connection.awaitFirmwareSessionClosure()
            try preparation.clientVerifier.verify(runtime.runtime, set: target.set)
            try workflow.advance(to: .verifyingBootloader)
            stage = "bootloader verification"
            var lastMatch: FirmwareUSBMatch = .disconnected
            for _ in 0..<30 {
                lastMatch = FirmwareUSBMatcher.match(original: originalUSB, current: discovery.devices())
                switch lastMatch {
                case .matched:
                    let verified = try await FirmwareBootloaderVerifier(discovery: discovery, probe: bootloaderProbe)
                        .verify(original: originalUSB, client: runtime.runtime.clientURL)
                    bootloader = verified
                    diagnostics = verified.diagnostic
                    try workflow.advance(to: .bootloaderReady)
                    try workflow.advance(to: .awaitingConfirmation)
                    progress = "Bootloader connection verified"
                    isWorking = false
                    return
                case .ambiguous:
                    workflow.fail(.ambiguousDevice, diagnostic: "More than one matching USB device was found.")
                    connection.releaseFirmwareReservation()
                    isWorking = false
                    return
                case .disconnected, .wrongDevice:
                    try await Task.sleep(for: .seconds(1))
                }
            }
            workflow.fail(lastMatch == .disconnected ? .bootloaderTimeout : .wrongDevice, diagnostic: "The expected PM5 bootloader did not appear.")
            connection.releaseFirmwareReservation()
        } catch {
            workflow.fail(stage == "matching client verification" ? .clientVerificationFailed : bootloaderFailure(for: error),
                          diagnostic: error.localizedDescription)
            diagnostics += "\nStage: " + stage + "\n" + technicalDetail(for: error)
            connection.releaseFirmwareReservation()
        }
        isWorking = false
    }

    func install(connection: ConnectionModel, confirmed: Bool) async {
        guard confirmed, !isWorking, workflow.phase == .awaitingConfirmation,
              clientStatus.validatedForInstall,
              let originalUSB, let runtime else { return }
        userConfirmed = true
        isWorking = true
        var stage = "pre-flash bootloader recheck"
        do {
            bootloader = try await FirmwareBootloaderVerifier(discovery: discovery, probe: bootloaderProbe)
                .verify(original: originalUSB, client: runtime.runtime.clientURL)
            stage = "matching client revalidation"
            try preparation.clientVerifier.verify(runtime.runtime, set: target.set)
            stage = "Fullimage revalidation"
            try payloadVerifier.verify(runtime, set: target.set)
            stage = "firmware safety preflight"
            let gate = try recheckedGate(connection: connection)
            try workflow.advance(to: .installing, gate: gate)
            progress = "Installing verified Main Firmware. Keep the PM5 connected."
            stage = "flash command preparation or execution"
            let result = try await executor.flash { try self.recheckedGate(connection: connection) }
            diagnostics += "\n" + result.output
            guard result.exitCode == 0 else {
                if developmentRecord != nil {
                    developmentRecord?.flashResult = "Failed: " + String(result.exitCode)
                    saveDevelopmentRecord()
                }
                let lower = result.output.lowercased()
                let requiresRepair = lower.contains("bootloader") && (lower.contains("old") || lower.contains("incompatible") || lower.contains("reject"))
                workflow.fail(requiresRepair ? (target.isRestore ? .bootloaderChangeRequired : .repairRequired) : .flashFailed, diagnostic: result.output)
                connection.releaseFirmwareReservation()
                isWorking = false
                return
            }
            verificationGate = gate
            try workflow.advance(to: .waitingForReconnect)
            progress = "Waiting for PM5 to reconnect"
            await waitForReconnect(connection: connection, gate: gate)
        } catch {
            if developmentRecord != nil {
                developmentRecord?.flashResult = "Aborted before completion: " + stage
                saveDevelopmentRecord()
            }
            let failure: FirmwareUpdateFailure = stage == "pre-flash bootloader recheck" ? bootloaderFailure(for: error) :
                stage == "matching client revalidation" ? .clientVerificationFailed :
                stage == "Fullimage revalidation" ? .fullimageVerificationFailed :
                stage == "firmware safety preflight" ? .preparationFailed :
                error as? FirmwarePreparationError == .clientVerificationFailed ? .clientVerificationFailed :
                error as? FirmwarePreparationError == .invalidFullimage ? .fullimageVerificationFailed :
                error as? FirmwarePreparationError == .integrityMismatch ? .preparationFailed : .flashFailed
            workflow.fail(failure, diagnostic: error.localizedDescription)
            diagnostics += "\nStage: " + stage + "\n" + technicalDetail(for: error)
            connection.releaseFirmwareReservation()
        }
        isWorking = false
    }

    private func technicalDetail(for error: Error) -> String {
        if let workflowError = error as? FirmwareWorkflowError { return workflowError.technicalDetail }
        return String(reflecting: error) + "\n" + error.localizedDescription
    }

    private func bootloaderFailure(for error: Error) -> FirmwareUpdateFailure {
        guard let error = error as? BootloaderCheckError else { return .bootloaderVerificationFailed }
        switch error {
        case .serialUnavailable: return .deviceDisconnected
        case .serialInUse, .commandFailed: return .bootloaderProbeFailed
        case .wrongDevice: return .wrongDevice
        case .multipleDevices: return .ambiguousDevice
        case .responseAbsent: return .bootloaderNotDetected
        case .malformedResponse: return .bootloaderResponseMalformed
        case .notInBootloader: return .bootloaderNotDetected
        }
    }

    func cancel(connection: ConnectionModel) {
        guard (try? workflow.cancel()) != nil else { return }
        connection.releaseFirmwareReservation()
        progress = "Cancelled"
    }

    private func recheckedGate(connection: ConnectionModel) throws -> FirmwareUpdateGate {
        guard let runtime, let profile = originalProfile, let bootloader,
              userConfirmed,
              connection.firmwareOperationActive,
              !connection.isActive,
              case .matched(let current) = FirmwareUSBMatcher.match(original: bootloader.original, current: discovery.devices()),
              current.contains(bootloader.endpoint.address) else {
            throw FirmwareWorkflowError.gateNotSatisfied
        }
        try preparation.clientVerifier.verify(runtime.runtime, set: target.set)
        try payloadVerifier.verify(runtime, set: target.set)
        return FirmwareUpdateGate(
            target: target,
            activeRuntime: runtime,
            profile: profile,
            bootloader: bootloader,
            platformIsMacOS: true,
            userInitiated: userConfirmed,
            operationIsExclusive: true
        )
    }

    var canRetryVerification: Bool {
        workflow.phase == .failed && workflow.transferFinished && verificationGate != nil && !isWorking
    }

    func verifyInstallation(connection: ConnectionModel) async {
        guard canRetryVerification, let gate = verificationGate else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try gate.activeRuntime.verify(set: gate.set)
            try preparation.clientVerifier.verify(gate.activeRuntime.runtime, set: gate.set)
            guard connection.reserveForFirmwareVerification() else { throw FirmwareWorkflowError.gateNotSatisfied }
            try workflow.resumeVerification()
            progress = "Reconnecting…"
            await waitForReconnect(connection: connection, gate: gate)
        } catch {
            workflow.fail(.clientVerificationFailed, diagnostic: error.localizedDescription)
            diagnostics += "\nVerification retry: " + technicalDetail(for: error)
            connection.releaseFirmwareReservation()
        }
    }

    private func waitForReconnect(connection: ConnectionModel, gate: FirmwareUpdateGate) async {
        guard let originalUSB else { return }
        defer { connection.releaseFirmwareReservation() }
        var lastConnectionError: String?
        for _ in 0..<reconnectAttempts {
            do {
                try Task.checkCancellation()
                if connection.status == .failed {
                    lastConnectionError = connection.errorMessage
                    diagnostics += "\nReconnect attempt: " + (lastConnectionError ?? "Client did not respond.")
                    try await connection.closeFirmwareVerificationSession()
                }
                switch FirmwareUSBMatcher.match(original: originalUSB, current: discovery.devices()) {
                case .matched(let device):
                    if let endpoint = connection.activeEndpoint, !device.contains(endpoint.address) {
                        try await connection.closeFirmwareVerificationSession()
                    }
                    if !connection.isActive, let address = device.preferredAddress {
                        progress = "Reconnecting to PM5…"
                        try preparation.clientVerifier.verify(gate.activeRuntime.runtime, set: gate.set)
                        try await connection.connectForFirmwareVerification(executable: gate.activeRuntime.runtime.clientURL,
                            endpoint: ConnectionEndpoint(transport: .usb, address: address))
                    }
                if let profile = connection.deviceProfile, connection.status == .connected {
                    do {
                        progress = "Verifying installed firmware…"
                        try workflow.advance(to: .verifying)
                        try workflow.verifyUpdatedDevice(profile, currentUSB: device, gate: gate)
                        if case .development(let candidate) = target, workflow.phase == .complete {
                            let exact = candidate.matchesReportedBuild(profile.firmware.version)
                            postFlashExactRevisionVerified = exact
                            if !exact { workflow.fail(.firmwareMismatch, diagnostic: "The expected development source revision was not reported.") }
                            progress = exact ? "Main Firmware installed and verified" :
                                "PM5 reconnected; exact installed revision remains unverified"
                            developmentRecord?.flashResult = "Completed"
                            developmentRecord?.reportedFirmwareBuild = profile.firmware.rawBuildString ?? profile.firmware.version
                            developmentRecord?.pairing = PM5Status.evaluate(profile: profile,
                                clientSourceCommit: candidate.fullCommit).pairing.rawValue
                            developmentRecord?.protocolState = connection.protocolMismatchDetected ? "Mismatch" : "Communicating"
                            saveDevelopmentRecord()
                            do {
                                if exact { try PM5DevelopmentActivationStore.applicationSupport.save(candidate) }
                            } catch {
                                diagnostics += "\nMatching client could not be retained for next launch: " + error.localizedDescription
                            }
                        } else {
                            progress = workflow.phase == .complete ? "Firmware verified" : "Verification failed"
                            if workflow.phase != .complete { recordDevelopmentFailure("Post-flash verification failed") }
                        }
                    } catch {
                        workflow.fail(.firmwareMismatch, diagnostic: error.localizedDescription)
                        recordDevelopmentFailure("Post-flash firmware mismatch")
                    }
                    if workflow.phase != .complete { try? await connection.closeFirmwareVerificationSession() }
                    return
                }
            case .ambiguous:
                workflow.fail(.ambiguousDevice, diagnostic: "Reconnect identity is ambiguous.")
                recordDevelopmentFailure("Reconnect identity ambiguous")
                try? await connection.closeFirmwareVerificationSession()
                return
            case .wrongDevice:
                workflow.fail(.wrongDevice, diagnostic: "A different USB device appeared.")
                recordDevelopmentFailure("Wrong device at reconnect")
                try? await connection.closeFirmwareVerificationSession()
                return
                case .disconnected:
                    progress = "Waiting for reader…"
                    if connection.isActive { try await connection.closeFirmwareVerificationSession() }
                }
                try await reconnectPause()
            } catch {
                workflow.fail(.clientConnectionFailed, diagnostic: error.localizedDescription)
                diagnostics += "\nReconnect: " + technicalDetail(for: error)
                try? await connection.closeFirmwareVerificationSession()
                recordDevelopmentFailure("Verification could not reconnect")
                return
            }
        }
        try? await connection.closeFirmwareVerificationSession()
        workflow.fail(.reconnectTimeout, diagnostic: lastConnectionError ?? "The expected PM5 did not reconnect with a verified firmware response.")
        recordDevelopmentFailure("Reconnect timed out")
    }

    private func recordDevelopmentFailure(_ reason: String) {
        guard developmentRecord != nil else { return }
        developmentRecord?.flashResult = workflow.transferFinished ? "Transfer completed; verification needed: " + reason : "Failed: " + reason
        saveDevelopmentRecord()
    }

    private func saveDevelopmentRecord() {
        guard let developmentRecord else { return }
        do {
            try PM5DevelopmentHistoryStore.designTest.save(developmentRecord)
        } catch {
            diagnostics += "\nDevelopment test history could not be saved: " + error.localizedDescription
        }
    }
}
