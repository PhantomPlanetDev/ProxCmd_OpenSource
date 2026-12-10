import SwiftUI

private struct CompareSource: Identifiable {
    let id: String
    let title: String
    let card: SavedCard
}

private struct CompareHelpInfo: Identifiable {
    let title: String
    let detail: String
    var id: String { title }
}

private enum CompareMode: String, CaseIterable {
    case saved = "Saved ↔ Saved"
    case live = "Saved ↔ Live Card"
}

struct CompareView: View {
    private static let basicFields: Set<String> = [
        "Tag Type", "Technology", "Frequency", "Chipset", "Physical Identifier", "Facility Code",
        "Card Number", "Card Type", "Memory", "Clock", "Bit Rate"
    ]
    let connection: ConnectionModel
    let library: CardLibrary
    var preferredSourceID: UUID? = nil
    @State private var sources: [CompareSource] = []
    @State private var artifacts: [UUID: [LibraryArtifact]] = [:]
    @State private var captures: [UUID: [DeepCapture]] = [:]
    @State private var helpInfo: CompareHelpInfo?
    @State private var leftID = ""
    @State private var rightID = ""
    @State private var leftDumpID: UUID?
    @State private var rightDumpID: UUID?
    @State private var comparison: CardComparison?
    @State private var errorMessage: String?
    @State private var showsRawOutput = false
    @State private var mode = CompareMode.saved
    @State private var liveCard: SavedCard?
    @State private var liveTask: Task<Void, Never>?
    @State private var readingLive = false
    @State private var differencesOnly = false
    @State private var availableWidth: CGFloat = 800

    private var columns: ComparisonColumnWidths { ComparisonColumnWidths(availableWidth: availableWidth - 28) }

    private var left: CompareSource? { sources.first { $0.id == leftID } }
    private var right: CompareSource? { sources.first { $0.id == rightID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeading("COMPARE")
                Picker("Mode", selection: $mode) {
                    ForEach(CompareMode.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 390)
                HStack {
                    sourcePicker(mode == .live ? "Saved" : "First", selection: $leftID)
                    if mode == .saved { sourcePicker("Second", selection: $rightID) }
                }
                if mode == .saved && artifacts.values.contains(where: { $0.contains(where: { $0.kind == .dump }) }) {
                    HStack {
                        dumpPicker("First dump", source: left, selection: $leftDumpID)
                        dumpPicker("Second dump", source: right, selection: $rightDumpID)
                    }
                }
                if mode == .saved {
                    Button("Compare") { compare() }
                        .buttonStyle(ProxControlStyle(role: .primary))
                        .disabled(left == nil || right == nil)
                } else {
                    HStack {
                        Button("Scan HF Card") { compareLive(.hf) }
                            .disabled(left == nil || readingLive || !connection.canCompareLive)
                        Button("Scan LF Tag") { compareLive(.lf) }
                            .disabled(left == nil || readingLive || !connection.canCompareLive)
                        if readingLive {
                            Button("Cancel") { cancelLive() }
                                .buttonStyle(ProxControlStyle(role: .secondary))
                        }
                    }
                    if readingLive { ProgressView("Reading live card…") }
                    if liveCard != nil { Text("Live observation · not saved").foregroundStyle(TerminalTheme.secondary) }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
                if let comparison { comparisonFields(comparison) }
                else if !readingLive {
                    WorkspaceEmptyState(title: "Choose records to compare",
                                        message: "Select saved records or a live card.",
                                        symbol: "doc.on.doc")
                        .frame(minHeight: 140)
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(TerminalTheme.surface)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Toggle("Differences Only", isOn: $differencesOnly)
                    .disabled(comparison == nil)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .onAppear { loadSources() }
        .onChange(of: leftID) { _, _ in leftDumpID = nil; comparison = nil }
        .onChange(of: rightID) { _, _ in rightDumpID = nil; comparison = nil }
        .onChange(of: mode) { _, _ in comparison = nil; liveCard = nil; showsRawOutput = false }
        .onDisappear { if readingLive { cancelLive() } }
        .popover(item: $helpInfo) { info in
            FieldHelpPopover(title: info.title, detail: info.detail)
        }
    }

    private func sourcePicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Select…").tag("")
            ForEach(sources) { source in Text(source.title).tag(source.id) }
        }
        .frame(maxWidth: .infinity)
    }

    private func dumpPicker(_ title: String, source: CompareSource?, selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text("No dump").tag(nil as UUID?)
            ForEach(artifacts[source?.card.id ?? UUID()]?.filter { $0.kind == .dump } ?? []) { artifact in
                Text(artifact.name).tag(artifact.id as UUID?)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func comparisonFields(_ result: CardComparison) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 10) {
                        if let left { recordHeader("FIRST", card: left.card) }
                        if let second = mode == .live ? liveCard : right?.card {
                            recordHeader("SECOND", card: second)
                        }
                    }
                    HStack(spacing: 10) {
                        tableHeading("FIELD", width: columns.field)
                        tableHeading("FIRST", width: columns.value)
                        tableHeading("SECOND", width: columns.value)
                        tableHeading("RESULT", width: columns.result)
                    }
                    .frame(width: columns.total, alignment: .leading)
                    ForEach(["Identity", "Credential", "Data", "Technical"], id: \.self) { group in
                        let fields = ComparisonPresentation.fields(result, differencesOnly: differencesOnly).filter { $0.group == group }
                        if !fields.isEmpty {
                            Text(group == "Technical" ? "CARD INFORMATION" : group.uppercased()).fontWeight(.semibold)
                                .foregroundStyle(TerminalTheme.orange).padding(.top, 8)
                            ForEach(fields) { field in
                                line(field.name, field.left, field.right, field.assessment)
                            }
                        }
                    }

            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if differencesOnly && ComparisonPresentation.fields(result, differencesOnly: true).isEmpty {
                Text("No differing fields in this comparison.").foregroundStyle(TerminalTheme.secondary)
            }
            if let summary = result.coverageSummary {
                Text(summary).foregroundStyle(TerminalTheme.secondary)
            }
            Button(showsRawOutput ? "Hide Raw Output" : "Show Raw Output") { showsRawOutput.toggle() }
            if showsRawOutput {
                if let left {
                    Text("FIRST · SCAN / READ").foregroundStyle(TerminalTheme.secondary)
                    RawOutputView(output: left.card.scanRawOutput + "\n" + left.card.readRawOutput)
                }
                if let second = mode == .live ? liveCard : right?.card {
                    Text("SECOND · SCAN / READ").foregroundStyle(TerminalTheme.secondary)
                    RawOutputView(output: second.scanRawOutput + "\n" + second.readRawOutput)
                }
            }
        }
    }

    private func line(_ name: String, _ first: String?, _ second: String?,
                      _ assessment: ComparisonAssessment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            HStack(spacing: 5) {
                Text(name)
                if !Self.basicFields.contains(name), let detail = TechnicalFieldHelp.description(for: name) {
                    Button {
                        helpInfo = CompareHelpInfo(title: name, detail: detail)
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.plain)
                    .help(detail)
                    .accessibilityLabel("About " + name)
                }
            }
            .frame(width: columns.field, alignment: .leading)
            comparisonValue(first)
            comparisonValue(second)
            Text(assessment.rawValue)
                .frame(width: columns.result, alignment: .leading)
                .foregroundStyle(assessment == .different || assessment == .onlyFirst || assessment == .onlySecond
                                 ? TerminalTheme.orange : assessment == .unavailable ? TerminalTheme.secondary
                                 : TerminalTheme.green)
        }
        .frame(width: columns.total, alignment: .leading)
        .padding(.vertical, 5)
        .background(assessment == .different || assessment == .onlyFirst || assessment == .onlySecond ?
                    TerminalTheme.orange.opacity(0.055) : .clear)
    }

    private func comparisonValue(_ value: String?) -> some View {
        CopyableValue(value: value ?? "—", label: "comparison value")
            .frame(width: columns.value, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .clipped()
            .textSelection(.enabled)
    }

    private func tableHeading(_ title: String, width: CGFloat) -> some View {
        Text(title).foregroundStyle(TerminalTheme.secondary).frame(width: width, alignment: .leading)
    }

    private func recordHeader(_ side: String, card: SavedCard) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(side).foregroundStyle(TerminalTheme.orange)
            Text(card.name).fontWeight(.medium)
            Text([card.identity.technology, card.formFactor].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(TerminalTheme.secondary)
            if !card.provenanceEvents.isEmpty { DeviceProvenanceBadges(events: card.provenanceEvents) }
            CaptureDepthView(depth: CaptureDepth.saved(card, captures: captures[card.id] ?? []))
        }
        .frame(width: (columns.total - 10) / 2, alignment: .leading)
        .padding(.vertical, 10)
        .background(TerminalTheme.surface)
    }

    private func compare() {
        guard let left, let right else { return }
        let firstDump = artifacts[left.card.id]?.first { $0.id == leftDumpID }
        let secondDump = artifacts[right.card.id]?.first { $0.id == rightDumpID }
        do {
            comparison = try library.compare(left.card, right.card, leftDump: firstDump, rightDump: secondDump)
            errorMessage = nil
            showsRawOutput = false
        } catch {
            comparison = nil
            errorMessage = error.localizedDescription
        }
    }

    private func compareLive(_ frequency: ScanFrequency) {
        guard let left else { return }
        readingLive = true
        comparison = nil
        liveCard = nil
        errorMessage = nil
        showsRawOutput = false
        liveTask = Task {
            do {
                let observation = try await LiveCardComparisonService.observe(frequency: frequency,
                                                                               connection: connection)
                try Task.checkCancellation()
                liveCard = observation
                comparison = CardComparisonService.compare(left.card, observation, leftCapture: captures[left.card.id]?.first)
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            readingLive = false
            liveTask = nil
        }
    }

    private func cancelLive() {
        liveTask?.cancel()
        if readingLive { _ = connection.cancelOperation() }
        readingLive = false
        liveTask = nil
    }

    private func loadSources() {
        library.reload()
        var loaded = [CompareSource]()
        for card in library.cards {
            loaded.append(CompareSource(id: "card.\(card.id)", title: card.name, card: card))
            do {
                let cardArtifacts = try library.artifacts(for: card)
                artifacts[card.id] = cardArtifacts
                captures[card.id] = try library.deepCaptures(for: card)
            } catch { errorMessage = error.localizedDescription }
        }
        sources = loaded
        if let preferredSourceID,
           loaded.contains(where: { $0.card.id == preferredSourceID }) {
            leftID = "card.\(preferredSourceID)"
            mode = .live
        } else if leftID.isEmpty { leftID = loaded.first?.id ?? "" }
        if rightID.isEmpty { rightID = loaded.dropFirst().first?.id ?? "" }
    }
}
