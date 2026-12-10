import SwiftUI
import AppKit

struct SavedCardDetailView: View {
    let card: SavedCard
    let library: CardLibrary
    let connection: ConnectionModel
    let emulation: EmulationService
    let keys: KeysLibrary
    let compareWithCard: ((UUID) -> Void)?
    @State private var showsDetails = false
    @State private var showsRawOutput = false
    @State private var actionError: String?
    @State private var details = LibraryRecordDetails()
    @State private var noteDraft = ""
    @State private var relatedCardID: UUID?
    @State private var relationshipKind = LibraryRelationshipKind.original
    @State private var showsRecordDetails = false
    @State private var deepCaptures: [DeepCapture] = []
    @State private var showsDeepData = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(card.name).font(.system(size: 18, weight: .medium, design: .monospaced))
                CaptureDepthView(depth: CaptureDepth.saved(card, captures: deepCaptures))
                if !card.provenanceBadges.isEmpty { DeviceProvenanceBadges(events: card.provenanceEvents) }
                if let formFactor = card.formFactor {
                    field("Tag Type", formFactor)
                }
                if let information = card.readInformation {
                    IClassInformationFields(information: information, showsDetails: $showsDetails)
                } else if let information = card.basicReadInformation {
                    BasicInformationFields(information: information)
                } else if let information = card.hidReadInformation {
                    field("Technology", information.technology)
                    field("Physical trace", information.physicalTrace)
                    field("Observed credential", information.observedCredential)
                    field("Chip", information.chipType)
                    field("Modulation", information.modulation)
                    field("Bit rate", information.bitRate)
                    if !information.credentialCandidates.isEmpty {
                        Text("POSSIBLE CREDENTIAL FORMATS · REPORTED BY PM5")
                            .foregroundStyle(TerminalTheme.orange)
                        ForEach(information.credentialCandidates.indices, id: \.self) { index in
                            let candidate = information.credentialCandidates[index]
                            Text([candidate.format, candidate.facilityCode.map { "FC \($0)" },
                                  candidate.cardNumber.map { "CN \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                } else {
                    field("Technology", card.identity.technology)
                    field("Identifier", card.identity.identifier)
                }
                if let capture = deepCaptures.first {
                    DisclosureRow("Deep Data · \(capture.regions.count) blocks · \(capture.coverage.rawValue)",
                                  isExpanded: $showsDeepData) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(capture.regions) { region in
                                Text("Block \(region.address)   " + region.bytes.map {
                                    String(format: "%02X", $0)
                                }.joined(separator: " "))
                                .textSelection(.enabled)
                            }
                        }
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { recordActions }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { recordActions }
                }
                if let actionError { Text(actionError).foregroundStyle(TerminalTheme.orange) }
                if let reason = EmulationCompatibility.reason(for: card) {
                    Text("Emulate: \(reason)").foregroundStyle(TerminalTheme.secondary)
                }
                if emulation.activeCardID == card.id, connection.emulationState != .idle {
                    HStack {
                        Text("Emulation: \(connection.emulationState.displayName)")
                        Button("Stop Emulation") { emulation.stop(connection: connection) }
                            .disabled(connection.emulationState == .stopping)
                    }
                }
                if !keys.dictionaries(for: card.id).isEmpty {
                    Text("SECURITY").fontWeight(.semibold)
                    ForEach(keys.dictionaries(for: card.id)) { dictionary in
                        Text("\(dictionary.name) · \(dictionary.family.rawValue)")
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                }
                DisclosureRow("Record details", isExpanded: $showsRecordDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !card.provenanceEvents.isEmpty {
                            Text("DEVICE HISTORY").foregroundStyle(TerminalTheme.secondary)
                            ForEach(card.provenanceEvents) { event in
                                Text(event.role.displayName + " — " + event.family.displayName)
                            }
                        }
                        Text("NOTES").foregroundStyle(TerminalTheme.secondary)
                        TextEditor(text: $noteDraft).frame(minHeight: 80)
                            .scrollContentBackground(.hidden)
                            .background(TerminalTheme.background)
                        Button("Save Notes") { saveNotes() }
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Relationship", selection: $relationshipKind) {
                                ForEach(LibraryRelationshipKind.allCases, id: \.self) { kind in
                                    Text(kind.rawValue).tag(kind)
                                }
                            }
                            Picker("Related item", selection: $relatedCardID) {
                                Text("Select item").tag(nil as UUID?)
                                ForEach(library.cards.filter { $0.id != card.id }) { related in
                                    Text(related.name).tag(related.id as UUID?)
                                }
                            }
                            Button("Add") { addRelationship() }
                                .disabled(relatedCardID == nil)
                        }
                        ForEach(details.relationships) { relationship in
                            let name = library.cards.first { $0.id == relationship.relatedCardID }?.name ?? "Missing item"
                            Text("\(relationship.kind.rawValue) · \(name)")
                        }
                    }
                    .padding(.top, 8)
                }
                Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") {
                    showsRawOutput.toggle()
                }
                if showsRawOutput {
                    if !card.scanRawOutput.isEmpty {
                        Text("SCAN OUTPUT").foregroundStyle(TerminalTheme.secondary)
                        RawOutputView(output: card.scanRawOutput)
                    }
                    if !card.readRawOutput.isEmpty {
                        Text("READ OUTPUT").foregroundStyle(TerminalTheme.secondary)
                        RawOutputView(output: card.readRawOutput)
                    }
                    if let capture = deepCaptures.first {
                        Text("DEEP DATA OUTPUT").foregroundStyle(TerminalTheme.secondary)
                        RawOutputView(output: capture.rawOutput)
                    }
                }
                LibraryArtifactsView(card: card, library: library)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(TerminalTheme.surface)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(TerminalTheme.border) }
        .onAppear(perform: loadDetails)
        .onChange(of: card.id) { _, _ in loadDetails() }
    }

    private var recordActions: some View {
        Group {
                    if let compareWithCard {
                        Button("Compare with Card") { compareWithCard(card.id) }
                    }
                    Button(card.isFavorite ? "Remove Favorite" : "Add Favorite") {
                        do {
                            try library.setFavorite(!card.isFavorite, for: card.id)
                            actionError = nil
                        } catch { actionError = error.localizedDescription }
                    }
                    Button("Export Record") { exportRecord() }
                }
    }

    private func field(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name.uppercased()).foregroundStyle(TerminalTheme.secondary)
            CopyableValue(value: value, label: name)
        }
    }

    private func loadDetails() {
        do {
            details = try library.details(for: card.id)
            deepCaptures = try library.deepCaptures(for: card)
            noteDraft = details.notes
            actionError = nil
        } catch { actionError = error.localizedDescription }
    }

    private func saveNotes() {
        details.notes = noteDraft
        persistDetails()
    }

    private func addRelationship() {
        guard let relatedCardID else { return }
        guard !details.relationships.contains(where: {
            $0.relatedCardID == relatedCardID && $0.kind == relationshipKind
        }) else { return }
        details.relationships.append(LibraryRelationship(id: UUID(), kind: relationshipKind,
                                                         relatedCardID: relatedCardID, createdAt: Date()))
        persistDetails()
    }

    private func persistDetails() {
        do { try library.saveDetails(details, for: card.id); actionError = nil }
        catch { actionError = error.localizedDescription; loadDetails() }
    }

    private func exportRecord() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = card.name + ".json"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do { try library.exportRecord(card, to: destination); actionError = nil }
        catch { actionError = error.localizedDescription }
    }
}
