import SwiftUI

enum AppAppearance: String, CaseIterable {
    case light
    case dark

    var colorScheme: ColorScheme { self == .light ? .light : .dark }
    var symbol: String { self == .light ? "sun.max.fill" : "moon.fill" }
    var accessibilityValue: String { self == .light ? "Light" : "Dark" }
    var darkModeEnabled: Bool { self == .dark }
    init(darkModeEnabled: Bool) { self = darkModeEnabled ? .dark : .light }
    var opposite: Self { self == .light ? .dark : .light }
}
