import SwiftUI

enum TerminalTheme {
    static let background = Color("ThemeBackground")
    static let surface = Color("ThemeSurface")
    static let sidebar = Color("ThemeSidebar")
    static let green = Color("ThemeGreen")
    static let orange = Color("ThemeOrange")
    static let border = Color("ThemeBorder")
    static let primary = Color("ThemePrimary")
    static let secondary = Color("ThemeSecondary")
}

struct MobilePanelRow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content.listRowBackground(colorScheme == .light ? Color("ThemeSidebar") : nil)
    }
}
