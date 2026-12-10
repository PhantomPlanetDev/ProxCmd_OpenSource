import SwiftUI

struct AppearanceRoot<Content: View>: View {
    @Bindable var preferences: AppPreferences
    @ViewBuilder var content: Content

    var body: some View {
        content
            .environment(preferences)
            .preferredColorScheme(preferences.appearance.colorScheme)
    }
}

struct AppearanceControl: View {
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: preferences.appearance.symbol)
                .font(.system(size: 17))
                .frame(width: 24)
                .accessibilityHidden(true)
            Toggle("Dark Mode", isOn: Binding(get: { preferences.appearance.darkModeEnabled }, set: {
                preferences.appearance = AppAppearance(darkModeEnabled: $0)
            }))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel("Dark Mode")
                .accessibilityValue(preferences.appearance.accessibilityValue)
        }
    }
}
