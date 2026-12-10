import SwiftUI

enum TerminalTheme {
    static let background = Color("ThemeBackground")
    static let surface = Color("ThemeSurface")
    static let sidebar = Color("ThemeSidebar")
    static let input = Color("ThemeInput")
    static let green = Color("ThemeGreen")
    static let primary = Color("ThemePrimary")
    static let secondary = Color("ThemeSecondary")
    static let muted = Color("ThemeMuted")
    static let border = Color("ThemeBorder")
    static let orange = Color("ThemeOrange")
    static let success = Color("ThemeSuccess")
    static let warning = Color("ThemeWarning")
    static let error = Color("ThemeError")
    static let selectedBackground = Color("ThemeSelectedBackground")
    static let selectedBorder = Color("ThemeSelectedBorder")
    static let rawSurface = Color("ThemeRawSurface")
    static let header = Color("ThemeHeader")
    static let disabled = Color("ThemeDisabled")
    static let terminalBackground = Color("ThemeTerminalBackground")
    static let terminalForeground = green
    static let terminalMuted = secondary

}

struct TerminalButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    var accented = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MacPresentation.body)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(!isEnabled && colorScheme == .light ? TerminalTheme.disabled : accented ? TerminalTheme.orange : TerminalTheme.green)
            .background(configuration.isPressed ? (colorScheme == .light ? TerminalTheme.selectedBackground : TerminalTheme.border) : hovering && isEnabled ? TerminalTheme.green.opacity(0.08) : colorScheme == .light ? TerminalTheme.input : TerminalTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: MacPresentation.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: MacPresentation.cornerRadius)
                    .strokeBorder(accented ? TerminalTheme.orange : TerminalTheme.border)
            }
            .opacity(isEnabled ? 1 : colorScheme == .light ? 1 : 0.4)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : MacPresentation.transition, value: hovering)
    }
}
