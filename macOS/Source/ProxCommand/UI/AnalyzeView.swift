import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AnalyzeView: View {
    let library: CardLibrary
    private let store = CaptureStore()
    @State private var captures: [CaptureRecord] = []
    @State private var selectedID: UUID?
    @State private var captureName = ""
    @State private var importing = false
    @State private var errorMessage: String?

    private var selected: CaptureRecord? { captures.first { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeading("ANALYZE")
            HStack {
                TextField("Capture name", text: $captureName)
                    .frame(maxWidth: 240)
                Button("Import Capture") { importing = true }
                    .disabled(captureName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Raw files stay intact; signed numeric samples can be previewed.")
                .foregroundStyle(TerminalTheme.secondary)
            if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
            HStack(alignment: .top, spacing: 12) {
                List(captures, selection: $selectedID) { capture in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(capture.name).lineLimit(2)
                        Text("\(capture.byteCount) bytes")
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                    .tag(capture.id)
                    .contextMenu {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: capture)])
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .listStyle(.inset)
                .frame(minWidth: 160, idealWidth: 200, maxWidth: 220)
                if let selected {
                    CaptureDetailView(record: selected, store: store, library: library,
                                      onLinked: { reload() })
                } else {
                    Text(captures.isEmpty ? "No captures imported" : "Select a capture")
                        .foregroundStyle(TerminalTheme.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                do {
                    let record = try store.importFile(url, name: captureName)
                    captureName = ""
                    errorMessage = nil
                    reload()
                    selectedID = record.id
                } catch { errorMessage = error.localizedDescription }
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func reload() {
        do { captures = try store.load() }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct CaptureDetailView: View {
    let record: CaptureRecord
    let store: CaptureStore
    let library: CardLibrary
    let onLinked: () -> Void
    @State private var data = Data()
    @State private var errorMessage: String?
    @State private var selectedCardID: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(record.name).font(.system(size: 17, weight: .medium, design: .monospaced))
                Text(record.sourceFileName).foregroundStyle(TerminalTheme.secondary)
                CopyableValue(value: record.sha256, label: "SHA-256")
                Text("FORMAT  \(record.format == .numericSamples ? "Numeric samples" : "Unparsed raw file")")
                Picker("Library record", selection: $selectedCardID) {
                    Text("Not linked").tag(nil as UUID?)
                    ForEach(library.cards) { card in Text(card.name).tag(card.id as UUID?) }
                }
                HStack {
                    Button("Save Link") {
                        do {
                            _ = try store.link(record, to: selectedCardID)
                            errorMessage = nil
                            onLinked()
                        } catch { errorMessage = error.localizedDescription }
                    }
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(for: record)])
                    }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
                if let samples = NumericSampleParser.parse(data) {
                    Text("SAMPLE PREVIEW").foregroundStyle(TerminalTheme.orange)
                    SampleWaveform(samples: samples)
                        .frame(height: 180)
                } else if !data.isEmpty {
                    Text("RAW PREVIEW · FIRST 256 BYTES").foregroundStyle(TerminalTheme.orange)
                    Text(data.prefix(256).map { String(format: "%02X", $0) }.joined(separator: " "))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: load)
        .onChange(of: record.id) { _, _ in load() }
    }

    private func load() {
        selectedCardID = record.linkedCardID
        do { data = try store.verifiedData(for: record); errorMessage = nil }
        catch { data = Data(); errorMessage = error.localizedDescription }
    }
}

private struct SampleWaveform: View {
    let samples: [Int]

    var body: some View {
        GeometryReader { size in
            Path { path in
                let step = max(1, samples.count / 512)
                let plotted = stride(from: 0, to: samples.count, by: step).map { samples[$0] }
                let peak = max(1, plotted.map { abs($0) }.max() ?? 1)
                for (index, value) in plotted.enumerated() {
                    let x = size.size.width * CGFloat(index) / CGFloat(max(1, plotted.count - 1))
                    let y = size.size.height * (0.5 - 0.45 * CGFloat(value) / CGFloat(peak))
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(TerminalTheme.green, lineWidth: 1)
        }
        .background(TerminalTheme.background)
        .overlay { Rectangle().strokeBorder(TerminalTheme.border) }
    }
}
