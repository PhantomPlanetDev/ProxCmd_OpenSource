import SwiftUI

struct DeviceProvenanceBadges: View {
    let events: [DeviceProvenanceEvent]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(DeviceProvenance.badges(for: events), id: \.self) { family in
                if let badge = family.badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(family == .icsDecoder ? TerminalTheme.orange : TerminalTheme.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .overlay {
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(TerminalTheme.border)
                        }
                        .accessibilityLabel(accessibilityLabel(for: family))
                }
            }
        }
    }

    private func accessibilityLabel(for family: PhysicalDeviceFamily) -> String {
        let roles = events.filter { $0.family == family }.map { $0.role.displayName }.uniqued()
        return roles.joined(separator: ", ") + " with " + family.displayName
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
