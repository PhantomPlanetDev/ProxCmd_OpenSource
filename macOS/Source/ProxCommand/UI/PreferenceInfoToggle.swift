import SwiftUI

enum ConnectionPreference: String, CaseIterable {
    case autoConnect = "Auto-connect (USB)"
    case pauseCharging = "Pause Charging on USB"

    var help: String { TechnicalFieldHelp.description(for: rawValue) ?? "" }
}

struct FieldHelpPopover: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.semibold)
            Text(detail).foregroundStyle(TerminalTheme.secondary)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(14)
        .frame(width: 290, alignment: .leading)
    }
}

struct PreferenceInfoToggle: View {
    let preference: ConnectionPreference
    @Binding var isOn: Bool
    @State private var showsHelp = false

    var body: some View {
        HStack(spacing: 8) {
            Toggle(preference.rawValue, isOn: $isOn)
                .toggleStyle(.checkbox)
            Button { showsHelp = true } label: { Image(systemName: "info.circle") }
                .buttonStyle(.plain)
                .accessibilityLabel("About " + preference.rawValue)
                .help(preference.help)
                .popover(isPresented: $showsHelp) {
                    FieldHelpPopover(title: preference.rawValue, detail: preference.help)
                }
        }
        .frame(maxWidth: 340, alignment: .leading)
    }
}

struct ConnectionPreferencesView: View {
    @Bindable var preferences: AppPreferences

    var body: some View {
        ForEach(ConnectionPreference.allCases, id: \.self) { preference in
            switch preference {
            case .autoConnect:
                PreferenceInfoToggle(preference: preference, isOn: $preferences.automaticallyConnectDevices)
            case .pauseCharging:
                PreferenceInfoToggle(preference: preference, isOn: $preferences.pauseChargingOnUSB)
            }
        }
    }
}
