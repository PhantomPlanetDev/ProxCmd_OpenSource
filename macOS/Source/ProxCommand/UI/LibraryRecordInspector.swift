import SwiftUI

struct LibraryRecordInspector: View {
    let card: SavedCard?
    let library: CardLibrary
    @State private var artifacts: [LibraryArtifact] = []
    @State private var message: String?

    var body: some View {
        ScrollView {
            if let card {
                VStack(alignment: .leading, spacing: MacPresentation.sectionSpacing) {
                    ScreenHeading("RECORD INSPECTOR")
                    Text(card.name).font(.system(size: 16, weight: .semibold))
                    group("IDENTITY") {
                        field("Technology", card.hidReadInformation?.technology ?? card.identity.technology)
                        field("Frequency", card.identity.frequency.rawValue)
                        field("Identifier", card.identity.identifier)
                        if let tagType = card.formFactor { field("Tag Type", tagType) }
                        if let chip = card.readInformation?.chip ?? card.hidReadInformation?.chipType { field("Chip", chip) }
                        if let memory = card.readInformation?.memory { field("Memory", memory) }
                    }
                    group("DATES") {
                        field("Created", card.createdAt.formatted(date: .abbreviated, time: .shortened))
                        field("Last Seen", card.lastSeenAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if !card.provenanceEvents.isEmpty {
                        group("SOURCE") {
                            ForEach(card.provenanceEvents) { event in
                                Text(event.role.displayName + " · " + event.family.displayName)
                            }
                        }
                    }
                    if !artifacts.isEmpty {
                        group("SAVED FILES") {
                            ForEach(artifacts) { artifact in
                                Text(artifact.name).fontWeight(.semibold)
                                Text("\(artifact.kind.displayName) · \(artifact.byteCount.formatted()) bytes")
                                    .foregroundStyle(TerminalTheme.secondary)
                                CopyableValue(value: artifact.sha256, label: "SHA-256")
                                    .font(MacPresentation.detail)
                            }
                        }
                    }
                    if let message { Text(message).foregroundStyle(TerminalTheme.orange) }
                }
                .padding(MacPresentation.panelPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                WorkspaceEmptyState(title: "No selection", message: "Select a Library record.", symbol: "sidebar.right")
            }
        }
        .font(MacPresentation.body)
        .foregroundStyle(TerminalTheme.green)
        .background(TerminalTheme.background)
        .task(id: card?.id) {
            artifacts = []
            message = nil
            guard let card else { return }
            do { artifacts = try library.artifacts(for: card) }
            catch { message = error.localizedDescription }
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).foregroundStyle(TerminalTheme.secondary)
            CopyableValue(value: value, label: label)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScreenHeading(title)
            content()
        }
    }
}
