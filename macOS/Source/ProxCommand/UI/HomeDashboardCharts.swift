import SwiftUI

struct HomeDashboardCharts: View {
    let technologies: [HomeCategoryCount]
    let frequencies: [HomeCategoryCount]
    let tagTypes: [HomeCategoryCount]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !technologies.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        breakdown("LIBRARY TECHNOLOGIES", values: technologies)
                        breakdown("LIBRARY FREQUENCIES", values: frequencies)
                        breakdown("LIBRARY TAG TYPES", values: tagTypes)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        breakdown("LIBRARY TECHNOLOGIES", values: technologies)
                        breakdown("LIBRARY FREQUENCIES", values: frequencies)
                        breakdown("LIBRARY TAG TYPES", values: tagTypes)
                    }
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .frame(maxWidth: .infinity, alignment: .leading)
        .proxPanel()
    }

    private func breakdown(_ title: String, values: [HomeCategoryCount]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).foregroundStyle(TerminalTheme.orange)
            ForEach(values.prefix(5)) { item in
                HStack(spacing: 12) {
                    Text(item.name).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(item.count.formatted()).foregroundStyle(TerminalTheme.green)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
