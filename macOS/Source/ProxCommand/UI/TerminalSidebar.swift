import SwiftUI

enum AppSection: String, CaseIterable, Codable, Identifiable {
    case home
    case scan
    case cards
    case compare
    case emulate
    case write
    case keys
    case securityTools
    case device
    case terminal
    case analyze
    case sessions
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "HOME"
        case .scan: "Scan"
        case .cards: "LIBRARY"
        case .compare: "Compare"
        case .emulate: "EMULATE"
        case .write: "WRITE"
        case .keys: "Key Vault"
        case .securityTools: "Security Tools"
        case .device: "Device"
        case .terminal: "TERMINAL"
        case .analyze: "Analyze"
        case .sessions: "Sessions"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .scan: "dot.radiowaves.left.and.right"
        case .cards: "creditcard"
        case .compare: "doc.on.doc"
        case .emulate: "rectangle"
        case .write: "square.and.pencil"
        case .keys: "key"
        case .securityTools: "lock.shield"
        case .device: "cpu"
        case .terminal: "terminal"
        case .analyze: "waveform.path"
        case .sessions: "folder"
        case .settings: "gearshape"
        }
    }

    var canHide: Bool { self != .home && self != .settings }

    var helpText: String {
        switch self {
        case .home: "Home shows reader status, connection information, recent activity, and useful app data."
        case .scan: "Scan searches for and identifies nearby HF cards and LF tags."
        case .cards: "Library stores the card, tag, dump, and credential records you have saved."
        case .compare: "A side-by-side technical view of two credential records."
        case .write: "Tools for writing supported credential data to compatible T55x7 tags."
        case .emulate: "Uses the connected reader to emulate a supported saved credential."
        case .device: "Shows the connected reader's hardware, firmware, and device information."
        case .terminal: "The direct Iceman command-line interface for the connected reader."
        case .keys: "Manage key dictionaries and securely stored RFID keys."
        case .securityTools: "Guided key checks and authenticated reads for the current card or tag."
        case .sessions: "Research notes and links to saved Library records and captures."
        case .analyze: "Tools for inspecting and interpreting saved RFID data."
        case .settings: "Preferences that control ProxCmd_ behavior and appearance."
        }
    }

    static let defaultOrder: [AppSection] = [
        .home, .scan, .cards, .compare, .write, .emulate, .device, .terminal,
        .keys, .securityTools, .sessions
    ]
}

struct TerminalSidebar: View {
    @Binding var selection: AppSection
    @Bindable var connection: ConnectionModel
    @Bindable var preferences: AppPreferences
    let collapsed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredSection: AppSection?

    private var rowAlignment: Alignment { collapsed ? .center : .leading }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(preferences.visibleSections) { destination in
                        section(destination)
                    }
                }
            }
            section(.settings)
            Rectangle().fill(TerminalTheme.border).frame(height: 1)
                .padding(.top, 4)
            if collapsed {
                Button { preferences.sidebarPresentation = .full } label: {
                    Image(systemName: connection.readOnlyMode ? "lock.fill" : "lock.open")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(connection.readOnlyMode ? TerminalTheme.green : TerminalTheme.orange)
                }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("collapsedReadOnlyControl")
                    .accessibilityLabel(connection.readOnlyMode ?
                                        "Blocks Security Tools and Terminal commands that write cards, change protected reader settings, or start active emulation. Reading, analysis, and help remain available." :
                                        "Read-Only Off. Warning: Read-Only Mode Disabled!")
                    .help(connection.readOnlyMode ?
                          "Blocks Security Tools and Terminal commands that write cards, change protected reader settings, or start active emulation. Reading, analysis, and help remain available." :
                          "Read-Only Off. Warning: Read-Only Mode Disabled!")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $connection.readOnlyMode) {
                        Label {
                            Text(connection.readOnlyMode ? "Read-Only" : "Read-Only Off")
                                .lineLimit(1)
                        } icon: {
                            Image(systemName: connection.readOnlyMode ? "lock.fill" : "lock.open")
                                .frame(width: 16, height: 18)
                        }
                    }
                    .toggleStyle(ReadOnlySwitchStyle())
                    .accessibilityIdentifier("readOnlyToggle")
                    .help(connection.readOnlyMode ?
                          "Blocks Security Tools and Terminal commands that write cards, change protected reader settings, or start active emulation. Reading, analysis, and help remain available." :
                          "Read-Only Off. Warning: Read-Only Mode Disabled!")
                    Text(connection.readOnlyMode ? "Protects against writes" : "Warning: Writes enabled")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(connection.readOnlyMode ? TerminalTheme.secondary : TerminalTheme.orange)
                        .lineLimit(1)
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.vertical, 12)
                .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, collapsed ? 8 : 12)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .frame(width: collapsed ? 72 : 196)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(TerminalTheme.sidebar)
        .onChange(of: preferences.hiddenSections) { _, hidden in
            if hidden.contains(selection) { selection = .home }
        }
        .onChange(of: connection.readOnlyMode) { _, readOnly in
            if readOnly && (selection == .write || selection == .securityTools || selection == .terminal) { selection = .home }
        }
    }

    private func section(_ destination: AppSection) -> some View {
        let selected = selection == destination
        let hovered = hoveredSection == destination
        let locked = (destination == .write || destination == .securityTools || destination == .terminal) && connection.readOnlyMode
        return Button { selection = destination } label: {
            HStack(spacing: 10) {
                if destination == .emulate { EmulateSymbol() }
                else {
                    Image(systemName: destination.icon)
                        .font(.system(size: MacPresentation.iconSize, weight: .medium))
                        .frame(width: 22)
                }
                if !collapsed { Text(destination.title).lineLimit(1) }
                if (destination == .write || destination == .securityTools || destination == .terminal) && connection.readOnlyMode && !collapsed {
                    Image(systemName: "lock.fill").font(.system(size: 10))
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .frame(maxWidth: .infinity, minHeight: MacPresentation.rowHeight, alignment: rowAlignment)
            .padding(.horizontal, collapsed ? 8 : 10)
            .foregroundStyle(colorScheme == .light && (locked || activeState == .inactive) ? TerminalTheme.disabled : selected ? TerminalTheme.orange : TerminalTheme.green)
            .background {
                RoundedRectangle(cornerRadius: MacPresentation.cornerRadius)
                    .fill(selected ? (colorScheme == .light ? TerminalTheme.selectedBackground : TerminalTheme.orange.opacity(activeState == .inactive ? 0.04 : 0.09)) :
                            hovered ? TerminalTheme.green.opacity(0.05) : .clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: MacPresentation.cornerRadius)
                    .strokeBorder(selected ? (colorScheme == .light ? TerminalTheme.selectedBorder : TerminalTheme.orange.opacity(0.32)) : .clear)
            }
            .contentShape(Rectangle())
            .opacity(colorScheme == .light ? 1 : activeState == .inactive ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hoveredSection = $0 ? destination : nil }
        .animation(reduceMotion ? nil : MacPresentation.transition, value: selected)
        .disabled((destination == .write || destination == .securityTools || destination == .terminal) && connection.readOnlyMode)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel((destination == .write || destination == .securityTools || destination == .terminal) && connection.readOnlyMode ?
                            destination.title + " locked while Read-Only is on" : destination.title)
        .help((destination == .write || destination == .securityTools || destination == .terminal) && connection.readOnlyMode ?
              "Turn Read-Only Off to use " + destination.title + "." :
              destination.title)
    }

}

private struct ReadOnlySwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 2)
                Capsule()
                    .fill(configuration.isOn ? TerminalTheme.green : TerminalTheme.secondary)
                    .frame(width: 31, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(TerminalTheme.background).frame(width: 14, height: 14).padding(2)
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

struct EmulateSymbol: View {
    var body: some View {
        Canvas { context, size in
            let middle = size.width / 2
            let card = CGRect(x: middle - 3.5, y: size.height / 2 - 5, width: 7, height: 10)
            context.stroke(Path(roundedRect: card, cornerRadius: 1), with: .foreground, lineWidth: 1.4)
            for distance in [5.5, 8.0] {
                for side in [-1.0, 1.0] {
                    var wave = Path()
                    let x = middle + side * distance
                    wave.move(to: CGPoint(x: x, y: size.height / 2 - 4))
                    wave.addQuadCurve(to: CGPoint(x: x, y: size.height / 2 + 4),
                                      control: CGPoint(x: x + side * 1.5, y: size.height / 2))
                    context.stroke(wave, with: .foreground, lineWidth: 1.2)
                }
            }
        }
        .frame(width: 20, height: 18)
        .accessibilityLabel("Emulate")
    }
}
