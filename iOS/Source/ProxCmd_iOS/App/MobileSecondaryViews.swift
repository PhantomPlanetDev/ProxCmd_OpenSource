import SwiftUI
import UniformTypeIdentifiers

struct MobileSettingsView: View {
    @Environment(\.expandedPhone) private var expandedPhone
    @Environment(MobileData.self) private var data
    @State private var clearingHistory = false
    var body: some View {
        @Bindable var preferences = data.preferences
        Form {
            MobilePageHeading(.settings)
            Section("Appearance") {
                Toggle(isOn: $preferences.dark) { Label(preferences.dark ? "Dark" : "Light", systemImage: preferences.dark ? "moon" : "sun.max") }.accessibilityIdentifier("appearance.dark")
            }.modifier(MobilePanelRow())
            Section("General") {
                Toggle("Workspace Restoration", isOn: $preferences.restoreWorkspace)
                    .accessibilityIdentifier("settings.restoreWorkspace")
                Toggle("Start from last opened tab", isOn: $preferences.startFromLastTab)
                    .disabled(preferences.restoreWorkspace)
                    .accessibilityIdentifier("settings.startFromLastTab")
                Text(preferences.restoreWorkspace ? "Restore both views and the divider. Locked tabs open Home." : "Off: open Home. Locked tabs open Home.")
                    .font(.caption).foregroundStyle(Color("ThemeSecondary"))
                Picker("Split-View Orientation", selection: $preferences.splitOrientation) {
                    ForEach(MobileSplitOrientation.allCases, id: \.self) { Text($0.title).tag($0) }
                }.accessibilityIdentifier("settings.splitOrientation")
            }.modifier(MobilePanelRow())
            if UIDevice.current.userInterfaceIdiom == .phone {
            Section("iPhone Duo") {
                Toggle("Auto Split View on Duo Open", isOn: $preferences.autoSplitOnDuoOpen)
                    .accessibilityIdentifier("settings.duoAutoSplit")
                if preferences.autoSplitOnDuoOpen {
                    Picker("View 2 on Duo Open", selection: $preferences.duoSecondView) {
                        ForEach(MobileDuoSecondView.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.accessibilityIdentifier("settings.duoSecondView")
                    let choices = data.destinations.filter { $0 != .terminal && data.canNavigate($0) }
                    Picker("Default Companion View", selection: Binding(
                        get: { choices.contains(preferences.duoDefaultDestination) ? preferences.duoDefaultDestination : .home },
                        set: { preferences.duoDefaultDestination = $0 }
                    )) {
                        ForEach(choices) { destination in Text(destination.rawValue).tag(destination) }
                    }.accessibilityIdentifier("settings.duoDefaultView")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Default Split Ratio")
                        Slider(value: Binding(
                            get: { Double(preferences.duoViewOnePercent) },
                            set: { preferences.duoViewOnePercent = Int($0) }
                        ), in: 30...70, step: 5)
                        .accessibilityLabel("View 1 default split ratio")
                        .accessibilityIdentifier("settings.duoSplitRatio")
                        Text("View 1 \(preferences.duoViewOnePercent)% · View 2 \(100 - preferences.duoViewOnePercent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color("ThemeSecondary"))
                            .accessibilityIdentifier("settings.duoSplitReadout")
                    }
                    Text("Choose where the current view opens when Duo unfolds. Terminal requires Read-Only Off.")
                        .font(.caption).foregroundStyle(Color("ThemeSecondary"))
                }
            }.modifier(MobilePanelRow())
            }
            Section("Sidebar") {
                Picker("Sidebar", selection: $preferences.menuMode) {
                    Text("Full").tag(MobileMenuMode.full)
                    Text("Slim").tag(MobileMenuMode.slim)
                    Text("Hidden").tag(MobileMenuMode.hidden)
                }.accessibilityIdentifier("settings.menuMode")
                Toggle("Auto-Hide Sidebar", isOn: $preferences.autoHideMenu).accessibilityIdentifier("settings.autoHide")
                NavigationLink("Menu Order & Visibility", value: MobileNavigationDestination.menu)
            }.modifier(MobilePanelRow())
            Section("Terminal") {
                Toggle("Keyboard Mode", isOn: Binding(
                    get: { preferences.keyboardMode ?? expandedPhone },
                    set: { preferences.keyboardMode = $0 }
                )).accessibilityIdentifier("settings.keyboardMode")
                Toggle("Save command history across launches", isOn: $preferences.persistHistory)
                Toggle("Restore Terminal output after restart", isOn: $preferences.persistOutput)
                Text("Restores output; commands do not rerun.").font(.caption).foregroundStyle(Color("ThemeSecondary"))
                Button("Clear Command History", role: .destructive) { clearingHistory = true }
                    .disabled(data.terminalHistory.isEmpty).accessibilityIdentifier("settings.clearHistory")
            }.modifier(MobilePanelRow())
            Section("About") {
                Text("ProxCmd_ Open Source")
                Text("Version " + InstalledApplicationVersion.current.version).accessibilityIdentifier("about.version")
                LabeledContent("Creator", value: "@PhantomPlanet")
                Text("The bundled client is based on RRG/Iceman proxmark3.").font(.caption).foregroundStyle(Color("ThemeSecondary"))
                NavigationLink("Iceman License", value: MobileNavigationDestination.license)
            }.modifier(MobilePanelRow())
        }.scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent)
        .alert("Clear Command History?", isPresented: $clearingHistory) {
            Button("Clear History", role: .destructive) { do { try data.clearTerminalHistory() } catch { data.error = error.localizedDescription } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Saved Commands, output and other app data are preserved.") }
    }
}

struct MobileMenuCustomizationView: View {
    @Environment(MobileData.self) private var data
    var body: some View {
        List {
            Section {
                ForEach(data.preferences.menuOrder) { route in
                    HStack {
                        Label { Text(route.rawValue) } icon: { MobileRouteIcon(route: route, size: 17) }
                        if route.canHide {
                            Toggle("Show " + route.rawValue, isOn: Binding(get: { !data.preferences.hiddenDestinations.contains(route) }, set: { data.preferences.setVisible($0, for: route) })).labelsHidden()
                        } else { Spacer(); Text("Always shown").font(.caption).foregroundStyle(Color("ThemeSecondary")) }
                    }
                }.onMove { offsets, target in data.preferences.moveMenu(from: offsets, to: target) }
            }.modifier(MobilePanelRow())
            Section { Button("Reset Sidebar") { data.preferences.resetMenu() } }.modifier(MobilePanelRow())
        }.environment(\.editMode, .constant(.active)).scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent).background(Color("ThemeBackground"))
            .navigationTitle("Sidebar").navigationBarTitleDisplayMode(.inline)
    }
}

struct MobileTerminalHeaderButtonStyle: ButtonStyle {
    var destructive = false
    var compact = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let accent = destructive ? Color.red : Color("ThemeGreen")
        configuration.label.font(.system(size: compact ? 12 : 14, weight: .medium, design: .monospaced))
            .foregroundStyle(accent.opacity(enabled ? 1 : 0.45))
            .padding(.horizontal, compact ? 7 : 10).frame(minHeight: compact ? 30 : 44)
            .background(configuration.isPressed ? Color("ThemeSurface") : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(destructive ? accent : Color("ThemeBorder")))
    }
}

struct MobileDeviceView: View {
    @Environment(MobileReader.self) private var reader
    var body: some View {
        ScrollView {
            MobilePageHeading(.device)
            VStack(spacing: 12) {
                MobileCard(title: "Hardware") {
                    Text(reader.profile?.hardware.displayName ?? reader.name).font(.headline)
                    if let hardware = reader.profile?.hardware {
                        LabeledContent("Family", value: hardware.family.rawValue)
                        LabeledContent("Variant", value: hardware.variant ?? "Unknown")
                        LabeledContent("MCU", value: hardware.microcontroller ?? "Unknown")
                        LabeledContent("Program Memory", value: hardware.flash ?? "Unknown")
                        LabeledContent("External Flash", value: hardware.externalFlash ?? "Unknown")
                    }
                }
                MobileCard(title: "Connection") {
                    LabeledContent("State", value: reader.state.rawValue)
                    LabeledContent("Connection", value: reader.transport?.rawValue ?? "N/A")
                    if !reader.endpoint.isEmpty { Text(reader.endpoint).font(.caption).textSelection(.enabled) }
                }
                MobileCard(title: "Battery / Wireless") {
                    if let percent = reader.battery.chargePercent { Label("\(percent)%", systemImage: "battery.100percent") }
                    if let firmware = reader.battery.firmware { LabeledContent("BWM", value: firmware) }
                    if reader.battery.rawOutput.isEmpty { Text("Not checked").font(.caption) }
                    Button("Refresh") { reader.refreshBattery() }.disabled(!reader.supportsCommands || reader.mock || reader.operation != nil)
                }
                MobileCard(title: "Identity") {
                    LabeledContent("Device Firmware", value: reader.profile?.publicFirmwareName ?? "Not identified")
                    LabeledContent("Client", value: MobileClientIdentity.display)
                    LabeledContent("Client Capabilities Version", value: String(MobileClientIdentity.capabilities))
                    LabeledContent("Client Source Revision", value: String(MobileClientIdentity.revision.prefix(9)))
                }
            }.padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 12)
        }
    }
}

struct MobileEmulateView: View {
    @Environment(MobileReader.self) private var reader
    @Environment(MobileData.self) private var data
    @State private var help = false
    var body: some View {
        List {
            MobilePageHeading(.emulate)
            Group {
            HStack { Button("Quick Read") { reader.quickRead() }.disabled(!reader.supportsCommands || reader.operation != nil); Button("About Quick Read", systemImage: "info.circle") { help = true }.labelStyle(.iconOnly) }
            if let operation = reader.operation { Text(operation); Button("Stop \(operation)") { reader.stopOperation() } }
            else if reader.emulation == .active { Text("Emulating"); Button("Stop Emulation") { reader.stopOperation() } }
            if !reader.supportsCommands { Text("Connect a compatible reader.") }
            if let quick = reader.quickCard { Text(quick.name); Button("Emulate Quick Read") { reader.startEmulation(quick) }.disabled(reader.operation != nil) }
            Section("Choose from Library") {
                ForEach(data.cards.sorted { $0.isFavorite && !$1.isFavorite }) { card in VStack(alignment: .leading) { Label(card.name, systemImage: card.isFavorite ? "star.fill" : "creditcard"); Text(emulationReason(card)).font(.caption); Button("Emulate") { reader.startEmulation(card, image: data.image(for: card)) }.disabled(!reader.supportsCommands || reader.operation != nil || reader.emulation == .active || EmulationCompatibility.command(for: card, image: data.image(for: card)) == nil) } }
                if data.cards.isEmpty { Text("No saved credentials") }
            }
        } .modifier(MobilePanelRow())
}.scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent)
        .sheet(isPresented: $help) { NavigationStack { ScrollView { Text("Quick Read creates a temporary record. Emulation requires a compatible payload. The record is not saved automatically.").padding() }.navigationTitle("Quick Read").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { help = false } } } } }
    }
    private func emulationReason(_ card: SavedCard) -> String {
        return EmulationCompatibility.reason(for: card, image: data.image(for: card)) ?? "Compatible saved payload"
    }
}

struct MobileWriteView: View {
    @Environment(MobileData.self) private var data
    var body: some View {
        ScrollView {
            MobileCard(title: "Write") {
                Text("Select a credential from Library to inspect its write requirements.")
                ForEach(data.cards) { card in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.name)
                        Text("A verified wireless backup, write and restore executor is not available for this format.").font(.caption).foregroundStyle(Color("ThemeSecondary"))
                    }
                }
            }.padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 12)
        }
    }
}

struct MobileSessionsView: View {
    @Environment(MobileData.self) private var data
    @State private var name = ""
    @State private var deleting: ResearchSession?
    var body: some View {
        List {
            MobilePageHeading(.sessions)
            Group {
            HStack { TextField("Session name", text: $name).mobileInput(); Button("Add") { do { try data.createSession(name); name = "" } catch { data.error = error.localizedDescription } }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            ForEach(data.sessions) { session in
                NavigationLink(value: MobileNavigationDestination.session(session.id)) { VStack(alignment: .leading) { Text(session.name); Text(session.updatedAt, style: .date).font(.caption) } }
                    .swipeActions { Button("Delete", role: .destructive) { deleting = session } }
            }
        } .modifier(MobilePanelRow())
}.scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent)
        .confirmationDialog("Delete \(deleting?.name ?? "Session")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { do { try data.deleteSession(deleting.id) } catch { data.error = error.localizedDescription } }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text("Only this Session is removed. Library records and external files are preserved.") }
    }
}

struct MobileSessionDetail: View {
    @Environment(MobileData.self) private var data
    let id: UUID
    @State private var notes = ""
    var body: some View {
        if let session = data.sessions.first(where: { $0.id == id }) {
            Form { Group { 
                TextField("Notes", text: $notes, axis: .vertical).mobileInput()
                Button("Save Notes") { do { var copy = session; copy.notes = notes; copy.updatedAt = .now; try data.sessionStore.save(copy); data.reload() } catch { data.error = error.localizedDescription } }
                Section("Referenced records") { ForEach(session.references) { Text($0.label) }; if session.references.isEmpty { Text("No linked records") } }
            } .modifier(MobilePanelRow())
}.navigationTitle(session.name).onAppear { notes = session.notes }
        }
    }
}
