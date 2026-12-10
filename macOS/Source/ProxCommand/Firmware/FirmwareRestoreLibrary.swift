import Foundation
import Observation

enum FirmwareVersionState: String, Equatable {
    case installed = "Installed"
    case downloaded = "Downloaded"
    case available = "Available"
}

struct FirmwareRestoreOption: Equatable, Identifiable {
    let id: String
    let displayName: String
    let state: FirmwareVersionState
    let candidate: ApprovedPM5Firmware?
    let isDownloaded: Bool
}

@MainActor
struct FirmwareRestoreLibrary {
    let catalog: FirmwareRestoreCatalog
    let store: FirmwareRuntimeStore

    func options(installedVersion: String?, discovery: FirmwareRestoreDiscovery?) throws -> [FirmwareRestoreOption] {
        let available = discovery?.verifiedPM5 ?? catalog.approved
        var options: [FirmwareRestoreOption] = []
        for candidate in catalog.approved where catalog.contains(candidate) {
            let downloaded = try store.retained(set: candidate.set) != nil
            let offered = available.contains(candidate) || downloaded
            guard offered else { continue }
            let state: FirmwareVersionState = installedVersion == candidate.set.release.version.description ? .installed : (downloaded ? .downloaded : .available)
            options.append(FirmwareRestoreOption(id: candidate.identifier, displayName: candidate.displayName, state: state, candidate: candidate, isDownloaded: downloaded))
        }
        if let installedVersion, !options.contains(where: { $0.state == .installed }) {
            options.insert(FirmwareRestoreOption(id: "installed-unmapped", displayName: installedVersion, state: .installed, candidate: nil, isDownloaded: false), at: 0)
        }
        return options.sorted {
            ($0.candidate?.set.release.version.release ?? 0) >
            ($1.candidate?.set.release.version.release ?? 0)
        }
    }
}

@MainActor
@Observable
final class FirmwareRestoreModel {
    private(set) var options: [FirmwareRestoreOption] = []
    private(set) var discovery: FirmwareRestoreDiscovery?
    private(set) var isRefreshing = false
    private(set) var errorMessage: String?
    var selectedIdentifier: String?

    let catalog: FirmwareRestoreCatalog
    private let store: FirmwareRuntimeStore
    private let listing: any RRGReleaseListing

    convenience init() {
        let catalog = FirmwareRestoreCatalog.production
        self.init(catalog: catalog, store: FirmwareRuntimeStore(root: FirmwareRuntimeStore.applicationSupport.root, approvedSources: catalog.approvedSources), listing: GitHubRRGReleaseListing())
    }

    init(catalog: FirmwareRestoreCatalog, store: FirmwareRuntimeStore, listing: any RRGReleaseListing) {
        self.catalog = catalog
        self.store = store
        self.listing = listing
    }

    var selectedOption: FirmwareRestoreOption? { options.first { $0.id == selectedIdentifier } }
    var selectedCandidate: ApprovedPM5Firmware? { selectedOption?.candidate }

    func reload(installedVersion: String?) {
        do {
            options = try FirmwareRestoreLibrary(catalog: catalog, store: store).options(installedVersion: installedVersion, discovery: discovery)
            if !options.contains(where: { $0.id == selectedIdentifier }) {
                selectedIdentifier = options.compactMap { $0.candidate }.max {
                    $0.set.release.version.release < $1.set.release.version.release
                }?.identifier
            }
            errorMessage = nil
        } catch {
            options = []
            selectedIdentifier = nil
            errorMessage = error.localizedDescription
        }
    }

    func refresh(installedVersion: String?) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        do {
            discovery = try await catalog.refresh(using: listing)
            reload(installedVersion: installedVersion)
        } catch {
            errorMessage = "Official RRG release list unavailable: " + error.localizedDescription
        }
        isRefreshing = false
    }

    func deleteDownload(_ candidate: ApprovedPM5Firmware, connection: ConnectionModel, update: FirmwareUpdateController) throws {
        guard catalog.contains(candidate), let runtime = try store.retained(set: candidate.set) else {
            throw FirmwarePreparationError.unsupportedSource
        }
        let isInUse = update.isUsingRuntime(candidate.set) || connection.firmwareOperationActive || connection.isUsingClient(runtime.clientURL)
        try store.delete(set: candidate.set, confirmed: true, isInUse: isInUse)
        reload(installedVersion: connection.deviceProfile?.firmware.version)
    }
}
