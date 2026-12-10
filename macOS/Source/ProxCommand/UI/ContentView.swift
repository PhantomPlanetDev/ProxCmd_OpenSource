import SwiftUI

struct ContentView: View {
    @State private var section = AppSection.home
    @State private var restoredStartup = false
    @State private var compareSourceID: UUID?
    @State private var sidebarOverlayVisible = false
    @State private var pointerOverSidebar = false
    @State private var terminal = TerminalHistory()
    @State private var protectedAccess = ProtectedAccessService()
    @State private var quickRead = QuickReadSession()
    @State private var pendingSection: AppSection?
    @State private var showsQuickLeave = false
    @State private var showsQuickSave = false
    @State private var leaveAfterStop = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var connection: ConnectionModel
    let preferences: AppPreferences
    @Bindable var library: CardLibrary
    let emulation: EmulationService
    let keys: KeysLibrary
    let keyVault: KeyVault
    let recovery: RecoveryService
    let security: SecurityService
    let deviceHistory: DeviceHistory
    let firmwareUpdate: FirmwareUpdateController
    let firmwareRestore: FirmwareRestoreModel

    private var automaticConnectionEnabled: Bool {
        AutomaticConnectionPolicy.allowsConnection(preference: preferences.automaticallyConnectDevices)
    }

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ConnectionHeader(connection: connection, emulation: emulation)
            }
            Rectangle().fill(TerminalTheme.border).frame(height: 1)
            ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if preferences.sidebarPresentation != .hidden {
                    TerminalSidebar(selection: $section, connection: connection, preferences: preferences,
                                    collapsed: preferences.sidebarPresentation == .slim)
                    Rectangle().fill(TerminalTheme.border).frame(width: 1)
                }
                VStack(spacing: 14) {
                    if section == .home {
                        HomeView(connection: connection, preferences: preferences, library: library, history: deviceHistory)
                    } else if section == .terminal {
                        TerminalView(connection: connection, history: terminal, preferences: preferences)
                    } else if section == .scan {
                        ScanView(connection: connection, library: library, keys: keys, security: security,
                                 openSecurityTools: { if !connection.readOnlyMode { section = .securityTools } })
                    } else if section == .cards {
                        CardsView(library: library, connection: connection, emulation: emulation, keys: keys,
                                  compareWithCard: { cardID in compareSourceID = cardID; section = .compare })
                    } else if section == .compare {
                        CompareView(connection: connection, library: library, preferredSourceID: compareSourceID)
                    } else if section == .emulate {
                        EmulateView(connection: connection, library: library, emulation: emulation,
                                    quickRead: quickRead, leaveQuickRead: { requestQuickLeave() })
                    } else if section == .write {
                        WriteView(library: library, connection: connection,
                                  compareWithCard: { cardID in compareSourceID = cardID; section = .compare })
                    } else if section == .keys {
                        KeysView(library: library, keys: keys, vault: keyVault)
                    } else if section == .securityTools {
                        SecurityToolsView(connection: connection, library: library, keys: keys,
                                          vault: keyVault, security: security, access: protectedAccess,
                                          openSection: { section = $0 })
                    } else if section == .device {
                        DeviceView(connection: connection, firmwareUpdate: firmwareUpdate,
                                   firmwareRestore: firmwareRestore, deviceHistory: deviceHistory)
                    } else if section == .settings {
                        SettingsView(preferences: preferences, connection: connection,
                                     deviceHistory: deviceHistory, terminalHistory: terminal,
                                     firmwareUpdate: firmwareUpdate)
                    } else if section == .sessions {
                        SessionsView(library: library)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(MacPresentation.windowPadding)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if preferences.sidebarPresentation == .hidden {
                Color.clear
                    .frame(width: 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering { sidebarOverlayVisible = true }
                    }
                if sidebarOverlayVisible {
                    TerminalSidebar(selection: $section, connection: connection, preferences: preferences,
                                    collapsed: false)
                        .background(TerminalTheme.background)
                        .overlay(alignment: .trailing) { Rectangle().fill(TerminalTheme.border).frame(width: 1) }
                        .onHover { hovering in
                            pointerOverSidebar = hovering
                            if !hovering {
                                Task {
                                    try? await Task.sleep(for: .milliseconds(350))
                                    if !pointerOverSidebar { sidebarOverlayVisible = false }
                                }
                            }
                        }
                        .zIndex(1)
                }
            }
            }
            .animation(reduceMotion ? nil : MacPresentation.transition, value: preferences.sidebarPresentation)
            .onChange(of: preferences.sidebarPresentation) { _, _ in sidebarOverlayVisible = false }
            .onChange(of: section) { _, _ in
                if preferences.sidebarPresentation == .hidden && sidebarOverlayVisible {
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        if !pointerOverSidebar { sidebarOverlayVisible = false }
                    }
                }
            }
        }
        .foregroundStyle(colorScheme == .light ? TerminalTheme.primary : TerminalTheme.green)
        .background(TerminalTheme.background)
        .tint(TerminalTheme.green)
        .buttonStyle(TerminalButtonStyle())
        .frame(minWidth: 860, minHeight: 560)
        .focusedSceneValue(\.workspaceNavigation, { destination in
            if !connection.readOnlyMode || (destination != .write && destination != .securityTools && destination != .terminal) { section = destination }
        })
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { preferences.sidebarPresentation = preferences.sidebarPresentation.next } label: {
                    Image(systemName: "sidebar.left")
                        .frame(width: 40, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sidebar: " + preferences.sidebarPresentation.rawValue)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .principal) {
                Text(section.title).font(MacPresentation.heading)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .automatic) {
                if preferences.sidebarPresentation == .hidden {
                    Button { preferences.sidebarPresentation = .full } label: {
                        Label(connection.readOnlyMode ? "Read-Only" : "Write Access",
                              systemImage: connection.readOnlyMode ? "lock.fill" : "lock.open")
                    }
                    .foregroundStyle(connection.readOnlyMode ? TerminalTheme.green : TerminalTheme.orange)
                    .accessibilityIdentifier("hiddenSidebarReadOnly")
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .task { await connection.monitorEndpoints() }
        .onChange(of: connection.activeCommand) { _, command in
            if command?.category == .scan {
                security.clearCurrentResult()
                protectedAccess.clear()
            }
        }
        .onChange(of: connection.scanResult?.rawOutput) { _, _ in
            security.clearCurrentResult()
            protectedAccess.clear()
        }
        .onAppear {
            if !restoredStartup {
                section = preferences.startupDestination(readOnly: connection.readOnlyMode)
                connection.restoreTerminalOutput(preferences.restoreTerminalOutput ? preferences.completedTerminalOutput : nil)
                restoredStartup = true
            }
            connection.configureDiscovery(enabled: preferences.automaticallyDiscoverDevices,
                                          automaticConnection: automaticConnectionEnabled)
            terminal.setPersistence(preferences.saveTerminalHistory)
            connection.onActivity = { profile, kind in
                deviceHistory.record(kind, profile: profile)
            }
            connection.onTerminalCommandCompleted = { [weak connection] command, output in
                if let connection { preferences.retainTerminalOutput(connection.terminalPaneOutput) }
                if preferences.autoCopyTerminalOutput {
                    TerminalTranscript.copy(command: command, output: output)
                }
            }
            if let profile = connection.deviceProfile, deviceHistory.device(for: profile) == nil {
                deviceHistory.record(.connected, profile: profile)
            }
        }
        .onChange(of: connection.emulationState) { _, state in
            emulation.refresh(connection: connection)
            if state == .idle && leaveAfterStop {
                leaveAfterStop = false
                completeQuickLeave()
            }
        }
        .onChange(of: section) { old, new in
            preferences.lastOpenedTab = new.rawValue
            if old == .emulate && new != .emulate && quickRead.isOpen {
                section = .emulate
                requestQuickLeave(to: new)
            }
        }
        .confirmationDialog(connection.emulationState != .idle ? "Stop emulation and leave?" : "Leave Quick Read?",
                            isPresented: $showsQuickLeave) {
            if quickRead.needsLeaveWarning {
                Button("Save to Library") { showsQuickSave = true }
            }
            Button(connection.emulationState != .idle ? "Stop & Leave" : "Leave", role: .destructive) {
                if connection.emulationState != .idle {
                    emulation.stop(connection: connection)
                    if connection.emulationState == .stopping { leaveAfterStop = true }
                } else {
                    completeQuickLeave()
                }
            }
            Button("Cancel", role: .cancel) { pendingSection = nil }
        } message: {
            if quickRead.needsLeaveWarning {
                Text("This credential hasn't been saved. You'll need to read it again to emulate it later.")
            }
        }
        .sheet(isPresented: $showsQuickSave) {
            if let card = quickRead.card {
                SaveCardView(technology: card.identity.technology,
                             identifier: card.identity.identifier,
                             identifierLabel: card.basicReadInformation?.identifierLabel ?? "CSN",
                             formFactorChoices: library.formFactorChoices) { name, formFactor, custom in
                    try quickRead.save(name: name, formFactor: formFactor,
                                       customFormFactor: custom, library: library)
                    if connection.emulationState == .idle { completeQuickLeave() }
                }
            }
        }
        .onChange(of: preferences.automaticallyDiscoverDevices) { _, value in
            connection.configureDiscovery(enabled: value, automaticConnection: automaticConnectionEnabled)
        }
        .onChange(of: preferences.automaticallyConnectDevices) { _, value in
            connection.configureDiscovery(enabled: preferences.automaticallyDiscoverDevices,
                                          automaticConnection: automaticConnectionEnabled)
        }
        .onChange(of: preferences.saveTerminalHistory) { _, value in terminal.setPersistence(value) }
        .onChange(of: connection.selectedRoute) { _, route in preferences.selectedConnectionRoute = route }
    }

    private func requestQuickLeave(to destination: AppSection? = nil) {
        pendingSection = destination
        guard connection.activeCommand == nil else { return }
        if quickRead.leaveState(emulationState: connection.emulationState) != .clear {
            showsQuickLeave = true
        } else {
            completeQuickLeave()
        }
    }

    private func completeQuickLeave() {
        quickRead.close()
        if let pendingSection { section = pendingSection }
        pendingSection = nil
    }
}
