import SwiftUI
import AppKit

private enum WriteSource: String, CaseIterable {
    case library = "Library"
    case favorites = "Favorites"
    case custom = "Custom"
}

struct WriteView: View {
    let library: CardLibrary
    let connection: ConnectionModel
    var compareWithCard: ((UUID) -> Void)? = nil
    @State private var source = WriteSource.library
    @State private var selectedCardID: UUID?
    @State private var model: CredentialWriteService?
    @State private var backupModel: T5577BackupService?
    @State private var backupName = ""
    @State private var selectedBackupID: UUID?
    @State private var showingBackupName = false
    @State private var showingRestoreConfirmation = false
    @State private var showingConfirmation = false

    private var sourceCards: [SavedCard] {
        source == .favorites ? library.cards.filter(\.isFavorite) : library.cards
    }

    private var selectedCard: SavedCard? { sourceCards.first { $0.id == selectedCardID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("WRITE")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(TerminalTheme.orange)
                if connection.operationReconnecting { Text(connection.scanStatus).foregroundStyle(TerminalTheme.secondary) }
                Text("Choose a credential source")
                Picker("Source", selection: $source) {
                    ForEach(WriteSource.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                if source == .custom {
                    Text("Writing a custom credential is not supported yet.")
                        .foregroundStyle(TerminalTheme.secondary)
                } else if sourceCards.isEmpty {
                    Text(source == .favorites ? "No favorite Library items." : "No saved Library items.")
                        .foregroundStyle(TerminalTheme.secondary)
                } else {
                    Picker("Saved credential", selection: $selectedCardID) {
                        Text("Select an item").tag(nil as UUID?)
                        ForEach(sourceCards) { card in
                            Text(card.name + " · " + (card.hidReadInformation?.technology ?? card.identity.technology))
                                .tag(card.id as UUID?)
                        }
                    }
                    .frame(maxWidth: 420)
                    if let selectedCard {
                        Text(selectedCard.name + " · " + (selectedCard.hidReadInformation?.technology ?? selectedCard.identity.technology))
                        if !selectedCard.provenanceBadges.isEmpty {
                            DeviceProvenanceBadges(events: selectedCard.provenanceEvents)
                        }
                        if CredentialWriteCommand(card: selectedCard) != nil {
                            Text("Compatible target: writable T55x7")
                                .foregroundStyle(TerminalTheme.secondary)
                            Button("Detect Target & Back Up") {
                                guard let model else { return }
                                Task { await model.prepare(selectedCard) }
                            }
                            .buttonStyle(TerminalButtonStyle(accented: true))
                            .disabled(connection.readOnlyMode || !connection.canExecute || model?.phase == .preparing)
                        } else {
                            Text("This saved item does not contain the data needed to write a supported T55x7 tag.")
                                .foregroundStyle(TerminalTheme.secondary)
                        }
                    }
                }
                if let model {
                    if model.phase == .preparing {
                        ProgressView("Inspecting and backing up target…")
                        Button("Stop Read") { model.requestStop() }.disabled(model.stopRequested)
                    }
                    if model.phase == .ready, let target = model.target, let selected = model.source {
                        Text("TARGET READY").fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
                        Text("T55x7 · Trace \(target.trace)")
                        Text("Write \(selected.hidReadInformation?.technology ?? selected.identity.technology) credential")
                        Text("Complete 48-byte backup saved and integrity checked.")
                            .foregroundStyle(TerminalTheme.secondary)
                        HStack {
                            Button("Cancel") { model.cancel() }
                            Button("Review Write") { showingConfirmation = true }
                                .buttonStyle(TerminalButtonStyle(accented: true))
                                .disabled(connection.readOnlyMode)
                        }
                    }
                    if model.phase == .writing || model.phase == .verifying {
                        ProgressView(model.stopRequested ? "Ending safely and verifying…" : model.phase == .writing ? "Writing credential…" : "Rereading and verifying…")
                        Button("End Write") { model.requestStop() }.disabled(model.stopRequested)
                        Text("An in-flight write must finish and be verified. Ending does not undo data already written.")
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                    if let verification = model.cloneVerification {
                        Text("WRITE VERIFICATION").fontWeight(.semibold)
                        if let description = verification.verifiedPayloadDescription, verification.verified {
                            Text(description).foregroundStyle(TerminalTheme.green)
                        }
                        HStack {
                            Text("Field").frame(width: 145, alignment: .leading)
                            Text("Expected").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Read Back").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Result")
                        }.foregroundStyle(TerminalTheme.secondary)
                        ForEach(verification.fields) { field in
                            HStack {
                                Text(field.id).frame(width: 145, alignment: .leading)
                                Text(field.expected ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                                Text(field.actual ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                                Text(field.status.rawValue)
                                    .foregroundStyle(field.status == .mismatch ? TerminalTheme.orange : TerminalTheme.green)
                            }
                        }
                    }
                    if model.phase == .verified { Text("CREDENTIAL VERIFIED").fontWeight(.semibold) }
                    if model.phase == .verified, let sourceID = model.source?.id,
                       let compareWithCard {
                        Button("Compare Full Card to Source") { compareWithCard(sourceID) }
                    }
                    if let error = model.errorMessage { Text(error).foregroundStyle(TerminalTheme.orange) }
                    if let backupURL = model.backupURL {
                        Button("Show Backup in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([backupURL])
                        }
                    }
                }
                backupControls
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear {
            library.reload()
            if model == nil { model = CredentialWriteService(connection: connection) }
            if backupModel == nil { backupModel = T5577BackupService(connection: connection, library: library) }
        }
        .onChange(of: source) { _, _ in selectedCardID = nil; model?.reset() }
        .onChange(of: selectedCardID) { _, _ in model?.reset() }
        .onChange(of: connection.readOnlyMode) { _, value in
            if value { showingConfirmation = false; model?.cancel() }
        }
        .onChange(of: backupModel?.phase) { _, phase in
            if phase == .readyToRestore { showingRestoreConfirmation = true }
        }
        .sheet(isPresented: $showingBackupName) { backupNameSheet }
        .sheet(isPresented: $showingRestoreConfirmation) { restoreConfirmationSheet }
        .sheet(isPresented: $showingConfirmation) {
            VStack(alignment: .leading, spacing: 14) {
                Text("CONFIRM CREDENTIAL WRITE")
                    .fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
                if let card = model?.source, let target = model?.target {
                    Text("Source: \(card.name)")
                    Text("Target: T55x7 · \(target.trace)")
                    Text("The target tag will be changed. A complete backup is saved.")
                        .foregroundStyle(TerminalTheme.secondary)
                }
                HStack {
                    Button("Write", role: .destructive) {
                        showingConfirmation = false
                        guard let model else { return }
                        Task { await model.confirm() }
                    }
                    .disabled(connection.readOnlyMode || model?.phase != .ready)
                    Spacer()
                    Button("Cancel") { showingConfirmation = false }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(TerminalTheme.green)
            .padding(20)
            .frame(width: 460)
            .background(TerminalTheme.background)
        }
    }

    private var backupControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BACKUPS").fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
            HStack(spacing: 12) {
                Button("Backup") {
                    backupModel?.suggestedName()
                    backupName = backupModel?.defaultName ?? ""
                    showingBackupName = true
                }
                .disabled(!connection.canExecute || backupModel?.phase == .inspecting)
                Button("Restore Last Backup") {
                    guard let backup = backupModel?.backups.first else { return }
                    Task { await backupModel?.prepareRestore(backup) }
                }
                .disabled(connection.readOnlyMode || !connection.canExecute || backupModel?.backups.isEmpty == true)
            }
            if let backups = backupModel?.backups, backups.count > 1 {
                Picker("Older backup", selection: $selectedBackupID) {
                    Text("Choose older backup").tag(nil as UUID?)
                    ForEach(backups.dropFirst()) { backup in
                        Text(backup.name).tag(backup.id as UUID?)
                    }
                }
                .frame(maxWidth: 420)
                if let selectedBackupID, let selected = backups.first(where: { $0.id == selectedBackupID }) {
                    Button("Restore Selected Backup") {
                        Task { await backupModel?.prepareRestore(selected) }
                    }
                    .disabled(connection.readOnlyMode || !connection.canExecute)
                }
            }
            if backupModel?.phase == .inspecting {
                ProgressView("Inspecting target…")
                if connection.canStopReadOperation { Button("Stop Read") { backupModel?.requestStop() }.disabled(backupModel?.stopRequested == true) }
            }
            if backupModel?.phase == .restoring {
                ProgressView(backupModel?.stopRequested == true ? "Stopping after the current verified block…" : "Restoring and verifying…")
                Button("Stop Restore") { backupModel?.requestStop() }.disabled(backupModel?.stopRequested == true)
                Text("Stops between verified blocks. Data already restored is not undone.").foregroundStyle(TerminalTheme.secondary)
            }
            if backupModel?.phase == .verified { Text("BACKUP RESTORED AND VERIFIED") }
            if let error = backupModel?.errorMessage { Text(error).foregroundStyle(TerminalTheme.orange) }
        }
    }

    private var backupNameSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("BACKUP TARGET").foregroundStyle(TerminalTheme.orange)
            TextField("Name", text: $backupName)
            Text("The target will be read. No card data will be changed.")
                .foregroundStyle(TerminalTheme.secondary)
            HStack {
                Button("Cancel") { showingBackupName = false }
                Spacer()
                Button("Save Backup") {
                    showingBackupName = false
                    Task { await backupModel?.create(name: backupName) }
                }
                .disabled(backupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(TerminalTheme.green)
        .padding(20)
        .frame(width: 440)
        .background(TerminalTheme.background)
    }

    private var restoreConfirmationSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("RESTORE BACKUP").foregroundStyle(TerminalTheme.orange)
            if let selected = backupModel?.selected {
                Text(selected.name)
                Text("T55x7 · \(selected.physicalIdentifier)")
            }
            Text("The target tag will be changed. A backup of its current contents is saved first.")
                .foregroundStyle(TerminalTheme.secondary)
            HStack {
                Button("Restore", role: .destructive) {
                    showingRestoreConfirmation = false
                    Task { await backupModel?.confirmRestore() }
                }
                .disabled(connection.readOnlyMode || backupModel?.phase != .readyToRestore)
                Spacer()
                Button("Cancel") {
                    showingRestoreConfirmation = false
                    backupModel?.cancelRestore()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(TerminalTheme.green)
        .padding(20)
        .frame(width: 460)
        .background(TerminalTheme.background)
    }
}
