import SwiftUI

struct EmulateView: View {
    let connection: ConnectionModel
    let library: CardLibrary
    let emulation: EmulationService
    let quickRead: QuickReadSession
    let leaveQuickRead: () -> Void
    @State private var selectedCardID: UUID?
    @State private var selectedImage: IClassImage?
    @State private var importMessage: String?
    @State private var showsSaveCard = false
    @State private var confirmsSavedBack = false
    @State private var backAfterStop = false
    @State private var librarySearch = ""
    @State private var activeStartedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var savedCards: [SavedCard] {
        library.cards.sorted {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var favorites: [SavedCard] { savedCards.filter(\.isFavorite) }
    private var libraryMatches: [SavedCard] {
        savedCards.filter {
            !$0.isFavorite && (librarySearch.isEmpty || $0.name.localizedCaseInsensitiveContains(librarySearch) ||
            $0.identity.technology.localizedCaseInsensitiveContains(librarySearch)
            )
        }
    }

    private var selectedCard: SavedCard? {
        if quickRead.isOpen { return quickRead.card }
        return savedCards.first { $0.id == selectedCardID }
    }

    @State private var showsQuickReadHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("EMULATE").fontWeight(.semibold)
                if quickRead.isOpen || selectedCardID != nil {
                    Button("Back") { back() }
                }
                if quickRead.isOpen {
                    quickReadContent
                } else if let selectedCard {
                    credentialContent(selectedCard)
                } else {
                    HStack(spacing: 8) {
                        Button("Quick Read") { selectedImage = nil; quickRead.open() }
                        Button { showsQuickReadHelp = true } label: { Image(systemName: "info.circle") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("About Quick Read")
                            .popover(isPresented: $showsQuickReadHelp) {
                                FieldHelpPopover(title: "Quick Read", detail: QuickReadSession.helpText)
                            }
                    }
                        .buttonStyle(TerminalButtonStyle(accented: true))
                    Text("FAVORITES").fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
                    ForEach(favorites) { card in savedCredentialRow(card) }
                    Text("CHOOSE FROM LIBRARY").fontWeight(.semibold).foregroundStyle(TerminalTheme.orange)
                    TextField("Search Library", text: $librarySearch).textFieldStyle(.roundedBorder)
                    if savedCards.isEmpty {
                        Text("No compatible credentials. Save a read or use Quick Read.")
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                    ForEach(libraryMatches) { card in savedCredentialRow(card) }
                }
                if let message = emulation.errorMessage ?? connection.errorMessage ?? connection.emulationMessage {
                    Text(message).foregroundStyle(TerminalTheme.orange)
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
        .onAppear {
            library.reload()
            if !quickRead.isOpen, let activeID = emulation.activeCardID,
               savedCards.contains(where: { $0.id == activeID }) {
                selectedCardID = activeID
                selectedImage = savedCards.first(where: { $0.id == activeID }).flatMap { library.emulationImage(for: $0) }
            }
        }
        .onChange(of: connection.activeCommand) { _, command in
            if command == nil { quickRead.advance(connection: connection) }
        }
        .onChange(of: connection.hidRead.result?.physicalTrace) { _, _ in quickRead.advance(connection: connection) }
        .onChange(of: connection.hidRead.message) { _, _ in quickRead.advance(connection: connection) }
        .onChange(of: connection.emulationState) { _, state in
            if state == .active { activeStartedAt = Date() }
            if state == .idle { activeStartedAt = nil }
            if state == .idle && backAfterStop {
                backAfterStop = false
                selectedCardID = nil
            }
        }
        .confirmationDialog("Stop emulation and go back?", isPresented: $confirmsSavedBack) {
            Button("Stop & Go Back") {
                emulation.stop(connection: connection)
                if connection.emulationState == .stopping { backAfterStop = true }
            }
            Button("Cancel", role: .cancel) { }
        }
        .sheet(isPresented: $showsSaveCard) {
            if let card = quickRead.card {
                SaveCardView(technology: card.identity.technology,
                             identifier: card.identity.identifier,
                             identifierLabel: card.basicReadInformation?.identifierLabel ?? "CSN",
                             formFactorChoices: library.formFactorChoices) { name, formFactor, custom in
                    try quickRead.save(name: name, formFactor: formFactor,
                                       customFormFactor: custom, library: library)
                }
            }
        }
    }

    private var quickReadContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if connection.activeCommand?.category == .scan || connection.canStopReadOperation {
                Button(connection.activeCommand?.category == .scan ? "Stop Scan" : "Stop Read") { _ = connection.cancelOperation() }
            }
            if connection.operationReconnecting { Text(connection.scanStatus).foregroundStyle(TerminalTheme.secondary) }
            if quickRead.card == nil {
                Text("QUICK READ").fontWeight(.semibold)
                HStack {
                    Button("HF Read") { quickRead.scan(.hf, connection: connection) }
                    Button("LF Read") { quickRead.scan(.lf, connection: connection) }
                }
                .disabled(!connection.canExecute)
            }
            if let message = quickRead.message {
                Text(message).foregroundStyle(TerminalTheme.secondary)
            }
            if let card = quickRead.card {
                credentialContent(card)
                if !quickRead.saved {
                    Button("Save to Library") { showsSaveCard = true }
                } else {
                    Text("Saved to Library").foregroundStyle(TerminalTheme.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func savedCredentialRow(_ card: SavedCard) -> some View {
        Button { selectedCardID = card.id; selectedImage = library.emulationImage(for: card); importMessage = nil } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.name).fontWeight(.semibold)
                    Text("\(card.hidReadInformation?.technology ?? card.identity.technology)  ·  \(card.identity.identifier)")
                        .foregroundStyle(TerminalTheme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .padding(10)
            .background(TerminalTheme.background)
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(TerminalTheme.border) }
        }
        .buttonStyle(.plain)
    }

    private func credentialContent(_ card: SavedCard) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(connection.emulationState == .idle ? (EmulationCompatibility.command(for: card, image: selectedImage) == nil ? "SAVED CREDENTIAL" : "READY TO EMULATE") :
                         connection.emulationState == .active ? "EMULATING" : connection.emulationState.displayName.uppercased())
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(connection.emulationState == .idle ? TerminalTheme.secondary : TerminalTheme.orange)
                    Text(card.name)
                        .font(.system(size: 24, weight: .semibold, design: .monospaced))
                        .lineLimit(2)
                    Text(card.hidReadInformation?.technology ?? card.identity.technology)
                        .foregroundStyle(TerminalTheme.green)
                    if let decoded = card.readInformation?.decodedCredentials.first,
                       card.readInformation?.decodedCredentials.count == 1 {
                        Text(decoded.format).foregroundStyle(TerminalTheme.secondary)
                        Text("Card Number / ID: " + decoded.cardNumber)
                    } else if let identifier = card.basicReadInformation?.identifier {
                        Text("Card Number / ID: " + identifier)
                    }
                    if card.identity.technology == "T5577" {
                        Text("T55x7 source media").foregroundStyle(TerminalTheme.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                EmulationSignalView(active: connection.emulationState == .active,
                                    starting: connection.emulationState == .starting,
                                    reduceMotion: reduceMotion)
                    .frame(maxWidth: 300)
            }
            .frame(maxWidth: .infinity, minHeight: 175, alignment: .topLeading)
            if connection.emulationState == .active, let activeStartedAt {
                TimelineView(.periodic(from: activeStartedAt, by: 1)) { context in
                    let elapsed = max(0, Int(context.date.timeIntervalSince(activeStartedAt)))
                    Text(String(format: "Session %02d:%02d", elapsed / 60, elapsed % 60))
                        .foregroundStyle(TerminalTheme.secondary)
                }
            }
            if card.identity.technology == "iCLASS / PicoPass", !quickRead.isOpen {
                Button("Import Dump") { importImage(for: card) }
                    .disabled(connection.emulationState != .idle)
                if let importMessage { Text(importMessage).foregroundStyle(TerminalTheme.orange) }
            }
            if let reason = EmulationCompatibility.reason(for: card, image: selectedImage) {
                Text(reason).foregroundStyle(TerminalTheme.secondary)
            } else if connection.emulationState != .idle && emulation.activeCardID == card.id {
                Button("STOP") { emulation.stop(connection: connection) }
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .frame(minWidth: 210, minHeight: 48)
                    .background(TerminalTheme.orange.opacity(0.15))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.orange) }
                    .disabled(connection.emulationState == .stopping)
            } else {
                Button("EMULATE") { emulation.start(card, connection: connection, image: selectedImage) }
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .frame(minWidth: 210, minHeight: 48)
                    .background(TerminalTheme.green.opacity(0.16))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.green) }
                    .shadow(color: TerminalTheme.green.opacity(0.22), radius: 8)
                    .disabled(!emulation.isAvailable(for: card, connection: connection, image: selectedImage) || !connection.canExecute)
                if let reason = emulation.unavailableReason(for: card, connection: connection, image: selectedImage) {
                    Text(reason).foregroundStyle(TerminalTheme.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(TerminalTheme.background)
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(TerminalTheme.border) }
    }

    private func importImage(for card: SavedCard) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try library.importEmulationImage(for: card, from: file)
            selectedImage = library.emulationImage(for: card)
            importMessage = nil
        } catch { importMessage = error.localizedDescription }
    }

    private func back() {
        if quickRead.isOpen {
            leaveQuickRead()
        } else if connection.emulationState != .idle && emulation.activeCardID == selectedCardID {
            confirmsSavedBack = true
        } else {
            selectedCardID = nil
        }
    }
}

private struct EmulationSignalView: View {
    let active: Bool
    let starting: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: active && !reduceMotion ? 0.4 : 2)) { timeline in
            let pulse = active && !reduceMotion ?
                0.52 + 0.43 * sin(timeline.date.timeIntervalSinceReferenceDate * 3) : 0.72
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let card = CGRect(x: center.x - 24, y: center.y - 38, width: 48, height: 76)
                context.stroke(Path(roundedRect: card, cornerRadius: 5),
                               with: .color(active ? TerminalTheme.orange : TerminalTheme.green), lineWidth: 2)
                for distance in [43.0, 65.0, 87.0] {
                    for side in [-1.0, 1.0] {
                        var wave = Path()
                        let x = center.x + side * distance
                        wave.move(to: CGPoint(x: x, y: center.y - 31))
                        wave.addQuadCurve(to: CGPoint(x: x, y: center.y + 31),
                                          control: CGPoint(x: x + side * 18, y: center.y))
                        context.stroke(wave, with: .color((active ? TerminalTheme.orange : TerminalTheme.green)
                            .opacity(active ? pulse : starting ? 0.45 : 0.2)), lineWidth: 2)
                    }
                }
            }
        }
        .frame(minHeight: 160)
        .accessibilityLabel(active ? "RF transmission active" : starting ? "Starting emulation" : "Ready to emulate")
    }
}
