import SwiftUI
import AppKit

struct SettingsView: View {
    @Bindable var preferences: AppPreferences
    let connection: ConnectionModel
    let deviceHistory: DeviceHistory
    let terminalHistory: TerminalHistory
    let firmwareUpdate: FirmwareUpdateController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heading("SETTINGS")
                section("APPEARANCE") {
                    AppearanceControl()
                }
                section("GENERAL") {
                    ConnectionPreferencesView(preferences: preferences)
                    Toggle("Start from last opened tab", isOn: $preferences.startFromLastTab)
                        .toggleStyle(.checkbox)
                    Text("Off: open Home. Locked tabs open Home.")
                        .foregroundStyle(TerminalTheme.secondary)
                    Toggle("Discover connected devices automatically", isOn: $preferences.automaticallyDiscoverDevices)
                    Button("Reset General Preferences") { preferences.resetGeneral() }
                }
                section("SIDEBAR") {
                    Picker("Sidebar", selection: $preferences.sidebarPresentation) {
                        ForEach(SidebarPresentation.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .frame(maxWidth: 280)
                    List {
                        ForEach(preferences.sidebarOrder) { destination in
                            HStack(spacing: SettingsLayout.columnSpacing) {
                                Label(destination.title, systemImage: destination.icon)
                                    .frame(width: SettingsLayout.labelWidth, alignment: .leading)
                                Group {
                                if destination.canHide {
                                    Toggle("Show \(destination.title)", isOn: Binding(
                                        get: { !preferences.hiddenSections.contains(destination) },
                                        set: { preferences.setVisible($0, for: destination) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.checkbox)
                                } else {
                                    Text("Always shown").foregroundStyle(TerminalTheme.secondary)
                                }
                                }
                                .frame(width: SettingsLayout.visibilityWidth, alignment: .leading)
                            }
                        }
                        .onMove { offsets, destination in
                            preferences.moveDisplayed(from: offsets, to: destination)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .frame(height: 300)
                    Button("Reset Sidebar") { preferences.resetSidebar() }
                }
                section("TERMINAL") {
                    Toggle("Save command history across launches", isOn: $preferences.saveTerminalHistory)
                        .toggleStyle(.checkbox)
                    Toggle("Restore Terminal output after restart", isOn: $preferences.restoreTerminalOutput)
                        .toggleStyle(.checkbox)
                    Text("Restores output; commands do not rerun.").foregroundStyle(TerminalTheme.secondary)
                    Toggle("Show output timestamps", isOn: $preferences.showTerminalTimestamps)
                    Button("Clear Command History") { terminalHistory.clear() }
                }
                section("ABOUT") {
                    Text("ProxCmd_ Open Source").font(.system(size: 16, weight: .medium, design: .monospaced))
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development")")
                    Text("The bundled client is based on RRG/Iceman proxmark3.")
                    Text("READER CLIENT").foregroundStyle(TerminalTheme.orange)
                    Text(connection.deviceProfile?.firmware.clientVersion ?? BundledClientVersion.current ?? "Unknown")
                    if let profile = connection.deviceProfile, profile.hardware.isProxmark5 {
                        let installed = PM5InstalledFirmwareIdentity(profile: profile)
                        Text("DEVICE FIRMWARE").foregroundStyle(TerminalTheme.orange)
                        Text(installed.displayVersion)
                        Text(installed.channel.rawValue + " · Reader communicating")
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                    HStack {
                        Button("Iceman License") {
                            if let url = Bundle.main.resourceURL?.appending(path: "ProxmarkClient.bundle/Contents/Resources/Iceman-LICENSE.txt") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Button("Release Notes") {
                            if let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "txt") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: SettingsLayout.formWidth, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .bold, design: .monospaced))
            .foregroundStyle(TerminalTheme.orange)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum SettingsLayout {
    static let formWidth: CGFloat = 520
    static let labelWidth: CGFloat = 200
    static let visibilityWidth: CGFloat = 120
    static let columnSpacing: CGFloat = 12
}
